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
    ShopColumnGutter = 20,
    ShopBuyButtonHeight = 60,
    ShopCreditButtonHeight = 40,
    ShopPageDotSize = 6,
    ShopPageDotSelectedWidth = 18,
};
