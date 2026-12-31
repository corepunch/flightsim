#include "../SkeletalStockTracks.h"

#include <assert.h>
#include <stdio.h>
#include <stdlib.h>

enum {
    Root = 64, Child = 80, Sibling = 96, Names = 112, Samples = 136,
    RootTranslation = Samples, RootRotation = 172,
    ChildTranslation = 220, ChildRotation = 232,
    SiblingTranslation = 248, SiblingRotation = 260,
    Length = 276
};

static void WriteU32(uint8_t *p, uint32_t value) {
    for (unsigned i = 0; i < 4; ++i) p[i] = (uint8_t)(value >> (i * 8));
}

static void WriteFloats(uint8_t *p, const float *values, unsigned count) {
    for (unsigned i = 0; i < count; ++i) {
        uint32_t bits;
        memcpy(&bits, values + i, sizeof(bits));
        WriteU32(p + i * 4, bits);
    }
}

static void MakeFixture(uint8_t bytes[Length]) {
    const uint32_t constant = UINT32_C(0x80000000);
    static const char paths[] = "Root\0Root/Child\0Rtwo";
    const uint32_t header[] = {Length, 3, 3, 49, Names, Samples, 0};
    const uint32_t tracks[] = {
        Names, UINT32_MAX, RootTranslation, RootRotation,
        Names + 5, 0, constant | ChildTranslation, constant | ChildRotation,
        Names + 16, UINT32_MAX, constant | SiblingTranslation, constant | SiblingRotation
    };
    memset(bytes, 0, Length);
    memcpy(bytes, "SKL1", 4);
    for (unsigned i = 0; i < sizeof(header) / sizeof(*header); ++i) WriteU32(bytes + 4 + 4 * i, header[i]);
    for (unsigned i = 0; i < sizeof(tracks) / sizeof(*tracks); ++i) WriteU32(bytes + Root + 4 * i, tracks[i]);
    for (unsigned i = 0; i < 32; ++i) bytes[32 + i] = (uint8_t)i;
    memcpy(bytes + Names, paths, sizeof(paths));
    WriteFloats(bytes + RootTranslation, (float[]){-0.0f, 0, FLT_MAX, 2, -0.0f, -FLT_MAX, 4, 6, 8}, 9);
    WriteFloats(bytes + RootRotation, (float[]){0, 0, 0, 1, 0, -0.0f, -0.6f, -0.8f, 0, 0, 0.6f, 0.8f}, 12);
    WriteFloats(bytes + ChildTranslation, (float[]){1, -0.0f, 3}, 3);
    WriteFloats(bytes + ChildRotation, (float[]){0, 0, -0.0f, -1}, 4);
    WriteFloats(bytes + SiblingRotation, (float[]){0, 0, 0, 1}, 4);
}

static void RejectU32(const uint8_t bytes[Length], size_t offset, uint32_t value) {
    uint8_t broken[Length];
    memcpy(broken, bytes, Length);
    WriteU32(broken + offset, value);
    SkeletalStockTracks clip = {.bytes = bytes, .jointCount = 1};
    assert(!SkeletalStockTracksOpen(&clip, broken, Length, NULL));
    assert(!clip.bytes && !clip.jointCount);
}

static void TestValidation(const uint8_t bytes[Length]) {
    SkeletalStockTracks clip;
    uint8_t invalid[Length + 1];
    memcpy(invalid, bytes, Length);
    invalid[Length] = 0;
    WriteU32(invalid + 4, Length + 1);
    assert(!SkeletalStockTracksOpen(&clip, invalid, sizeof(invalid), NULL));
    for (size_t size = 0; size < Length; ++size) {
        memcpy(invalid, bytes, Length);
        WriteU32(invalid + 4, (uint32_t)size);
        assert(!SkeletalStockTracksOpen(&clip, invalid, size, NULL));
    }
    assert(!SkeletalStockTracksOpen(&clip, NULL, Length, NULL));
    assert(!SkeletalStockTracksOpen(NULL, bytes, Length, NULL));
    uint8_t wrongDigest[32] = {0};
    assert(!SkeletalStockTracksOpen(&clip, bytes, Length, wrongDigest));
    assert(SkeletalStockTracksOpen(&clip, bytes, Length, bytes + 32));

    RejectU32(bytes, 0, 0);
    RejectU32(bytes, 4, Length - 1);
    RejectU32(bytes, 8, 0);
    RejectU32(bytes, 8, 513);
    RejectU32(bytes, 12, 1);
    RejectU32(bytes, 12, 4097);
    RejectU32(bytes, 16, 0);
    RejectU32(bytes, 16, 1001);
    RejectU32(bytes, 20, Names - 4);
    RejectU32(bytes, 24, Samples - 1);
    RejectU32(bytes, 24, Samples + 4);
    RejectU32(bytes, 24, UINT32_MAX);
    RejectU32(bytes, 28, 1);
    RejectU32(bytes, Root, Names + 1);
    RejectU32(bytes, Root + 4, 0);
    RejectU32(bytes, Child + 4, 1);
    RejectU32(bytes, Child + 4, UINT32_MAX);
    RejectU32(bytes, Child + 8, ChildTranslation);
    RejectU32(bytes, Root + 8, UINT32_C(0x80000000) | RootTranslation);
    RejectU32(bytes, Root + 12, RootRotation + 4);
    RejectU32(bytes, Child + 12, UINT32_C(0xc0000000) | ChildRotation);
    RejectU32(bytes, RootTranslation + 4, UINT32_C(0x7f800000));
    RejectU32(bytes, RootTranslation + 8, UINT32_C(0x7fc00000));
    RejectU32(bytes, RootRotation + 12, 0);
    RejectU32(bytes, RootRotation + 12, UINT32_C(0x40000000));
    RejectU32(bytes, RootRotation + 12, UINT32_C(0x7fc00000));
    RejectU32(bytes, Samples - 4, UINT32_C(0x01000000));

    memcpy(invalid, bytes, Length);
    invalid[Names + 9] = 'x'; // RootxChild still has a parent descriptor.
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    invalid[Names + 10] = '/';
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    invalid[Names] = '/';
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    invalid[Names + 14] = '/';
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    invalid[Names + 14] = 0x80;
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    memset(invalid + Names + 16, 'a', Samples - Names - 16);
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
    memcpy(invalid, bytes, Length);
    memcpy(invalid + Names + 16, "Root", 4);
    assert(!SkeletalStockTracksOpen(&clip, invalid, Length, NULL));
}

static void TestSampling(const uint8_t bytes[Length]) {
    SkeletalStockTracks clip;
    assert(SkeletalStockTracksOpen(&clip, bytes, Length, NULL));
    assert(clip.jointCount == 3 && clip.frameCount == 3 && clip.framesPerSecond == 49);
    assert(!strcmp(SkeletalStockTracksJointPath(&clip, 0), "Root"));
    assert(!strcmp(SkeletalStockTracksJointPath(&clip, 1), "Root/Child"));
    assert(!strcmp(SkeletalStockTracksJointPath(&clip, 2), "Rtwo"));
    assert(!SkeletalStockTracksJointPath(&clip, 3));
    assert(SkeletalStockTracksJointParent(&clip, 0) == UINT32_MAX);
    assert(SkeletalStockTracksJointParent(&clip, 1) == 0);

    const double duration = SkeletalStockTracksDuration(&clip);
    assert(duration == 2.0 / 49);
    float t[3], r[4];
    assert(SkeletalStockTracksSample(&clip, 0, -10, true, t, r));
    assert(signbit(t[0]) && r[3] == 1);
    assert(SkeletalStockTracksSample(&clip, 0, 0.5 / 49, false, t, r));
    assert(fabs(t[0] - 1) < 1e-6 && fabs((double)t[2]) / FLT_MAX < 1e-6);
    assert(fabs(r[2] - sqrt(0.1)) < 1e-6 && fabs(r[3] - sqrt(0.9)) < 1e-6);
    assert(SkeletalStockTracksSample(&clip, 0, 1.0 / 49, false, t, r));
    assert(t[0] == 2 && signbit(t[1]) && r[2] == -0.6f && r[3] == -0.8f && signbit(r[1]));
    assert(SkeletalStockTracksSample(&clip, 0, 1.5 / 49, false, t, r));
    assert(t[0] == 3 && t[1] == 3 && r[2] == -0.6f && r[3] == -0.8f);
    assert(SkeletalStockTracksSample(&clip, 0, duration, true, t, r));
    assert(signbit(t[0]) && r[3] == 1);
    assert(SkeletalStockTracksSample(&clip, 0, duration * 1.25, true, t, r));
    assert(fabs(t[0] - 1) < 1e-6 && fabs(r[2] - sqrt(0.1)) < 1e-6);
    assert(SkeletalStockTracksSample(&clip, 0, duration, false, t, r));
    assert(t[0] == 4 && r[2] == 0.6f && r[3] == 0.8f && !signbit(r[1]));
    assert(SkeletalStockTracksSample(&clip, 0, DBL_MAX, false, t, r));
    assert(t[0] == 4 && r[2] == 0.6f);

    SkeletalStockTracksFrame frame;
    assert(SkeletalStockTracksPrepareFrame(&clip, 1.25 / 49, true, &frame));
    assert(SkeletalStockTracksSampleFrame(&clip, &frame, 1, t, r));
    assert(t[0] == 1 && signbit(t[1]) && t[2] == 3);
    assert(signbit(r[2]) && r[3] == -1);
    assert(!SkeletalStockTracksSampleFrame(&clip, &frame, 3, t, r));
    assert(!SkeletalStockTracksSample(&clip, 0, NAN, false, t, r));
    assert(!SkeletalStockTracksSample(&clip, 0, INFINITY, true, t, r));
}

int main(void) {
    uint8_t storage[Length + 1];
    uint8_t *bytes = storage + 1; // Deliberately allow an unaligned borrowed buffer.
    MakeFixture(bytes);
    TestValidation(bytes);
    TestSampling(bytes);
    puts("SKL1 stock track checks passed");
    return EXIT_SUCCESS;
}
