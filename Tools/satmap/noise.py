"""Seeded noise fields and hashes.

Fields are made on the texel grid in the frequency domain, which makes them
wrap, and are resampled to the canvas, so a patch has the same layout at any
supersampling. Hashes give each block, parcel and house its own numbers from
its identity alone: an object keeps its look whatever else changes in a patch.
"""

import zlib

import numpy as np

from .grid import PATCH


def stream(seed, name):
    return np.random.default_rng([seed, zlib.crc32(name.encode())])


def _field(canvas, rng, response):
    white = rng.standard_normal((PATCH, PATCH))
    frequency = np.hypot(np.fft.fftfreq(PATCH)[:, None], np.fft.rfftfreq(PATCH)[None, :])
    spectrum = np.fft.rfft2(white) * response(np.maximum(frequency, 1e-9))
    spectrum[0, 0] = 0
    half = PATCH // 2
    padded = np.zeros((canvas.size, canvas.size // 2 + 1), dtype=complex)
    padded[:half, :half + 1] = spectrum[:half]
    padded[-half:, :half + 1] = spectrum[half:]
    field = np.fft.irfft2(padded, s=(canvas.size, canvas.size))
    return (field / field.std()).astype(np.float32)


def fractal(canvas, rng, wavelength, rolloff=1.6):
    """Unit-variance noise whose features are `wavelength` texels and smaller.

    Amplitude falls as frequency ** -rolloff: 1.5 to 2 reads as terrain,
    1 as mottled ground.
    """
    def response(frequency):
        ratio = frequency * wavelength
        return np.where(ratio < 1, ratio ** 2, ratio ** -rolloff)
    return _field(canvas, rng, response)


def band(canvas, rng, wavelength, octaves=0.45):
    """Unit-variance noise of blobs about `wavelength` texels apart."""
    return _field(canvas, rng, lambda frequency: np.exp(-0.5 * (np.log2(frequency * wavelength) / octaves) ** 2))


_M1, _M2 = np.uint64(0xBF58476D1CE4E5B9), np.uint64(0x94D049BB133111EB)


def mix(*values):
    """A 64-bit hash of integers or integer arrays, which broadcast."""
    result = np.atleast_1d(np.uint64(0x9E3779B97F4A7C15))
    for value in values:
        value = np.atleast_1d(value)
        if value.dtype != np.uint64:
            value = value.astype(np.int64).astype(np.uint64)
        result = result ^ value
        result = (result ^ (result >> np.uint64(30))) * _M1
        result = (result ^ (result >> np.uint64(27))) * _M2
        result = result ^ (result >> np.uint64(31))
    return result


def uniform(hashed):
    """A hash as a float in [0, 1)."""
    return (hashed >> np.uint64(40)).astype(np.float32) * np.float32(1 / (1 << 24))
