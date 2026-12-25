// Final static mesh spans. No scene, material, allocator or mapping ownership.
// The caller keeps immutable file bytes alive. Parsing allocates no heap memory.
#ifndef FLIGHT_MESH_STATIC_SECTIONS_H
#define FLIGHT_MESH_STATIC_SECTIONS_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

enum { MSHeaderBytes=64, MSSectionBytes=24, MSFloatBytes=4,
       MSPositionOffset=0, MSNormalOffset=12, MSUVOffset=24, MSVertexStride=32, MSColorStride=16 };
// Owner-selected admission limits; a valid-format asset is not automatically
// within the active world’s resource budget. No parser allocation depends on them.
typedef struct {
    uint32_t fileBytes, sections, verticesPerSection, groupsPerSection, indicesPerGroup;
    uint32_t totalVertices, totalTriangles, materialSlots;
} MSBudget;
typedef struct { const uint8_t *p; size_t n; } MSSpan;
typedef struct { MSSpan body; uint32_t sections; } MSFile;
typedef struct {
    uint64_t key;
    uint32_t vertices, groups, width;
    MSSpan attributes, colors, elements;
} MSSection;
typedef struct { uint32_t slot, count; MSSpan indices; } MSGroup;

// Check the entire file before publishing any sections. A false result leaves
// out empty. Decoding the float/index streams themselves requires a LE host.
bool MSValidate(const void *bytes, size_t length, const uint8_t source[32], MSBudget budget, MSFile *out);
// Advance a bounded cursor (starting with file.body / section.elements).
bool MSNextSection(MSSpan *cursor, MSSection *out);
bool MSNextGroup(MSSpan *cursor, uint32_t width, MSGroup *out);
#endif
