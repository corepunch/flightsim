#pragma once

#include <stdbool.h>
#include <stdint.h>

// Quote the next rank and return the new balance only if the offer is valid.
static inline bool ShopCheckout(int64_t balance, int64_t price, int64_t rank, int64_t limit,
                                int64_t *remaining) {
    if (rank < 0 || rank >= limit || price < 0 || price > balance) return false;
    *remaining = balance - price;
    return true;
}

// Showroom spacing and controls for native and in-game shop views.
enum {
    ShopPageDotSize = 6,
    ShopPageDotSelectedWidth = 18,
    ShopReflectionCategory = 1 << 8,
};

// SceneKit filters the reflection while sampling the small render target.
static const double ShopReflectionResolutionScale = 0.125;

// SCNFloor supplies the planar reflection. Clip its square to the round deck in model space.
static inline const char *ShopReflectionDeckMask(void) {
    return "#pragma arguments\n"
           "float deckRadius;\n"
           "#pragma body\n"
           "float2 deck = (scn_node.inverseModelViewTransform * float4(_surface.position, 1.0)).xz;\n"
           "if (dot(deck, deck) > deckRadius * deckRadius) discard_fragment();\n";
}
