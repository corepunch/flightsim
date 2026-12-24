# Economy references

How Elite (1984) built its trading economy, how later Elite games changed it, and
what Driftline does today (`origin/qa/driftline-economy-loop`, b526e6bf). The aim
is to keep the original's readable rules and progression while fixing the places
where Driftline's market is solved too easily.

## What Driftline does today

| Piece | What it is | Where it lives |
|---|---|---|
| Market | 12 goods × 5 stations, no per-visit reroll. A quote is a hash of station seed, station id and commodity id, scaled by economy price/stock modifiers and commodity volatility | `games/driftline/game/DTrade.m` (`rebuildMarkets`), `data/trade/*.json` |
| Seed formula | `h = seed*16777619`; for `station`, `commodity`: XOR each UTF-8 byte then multiply by `16777619`, then XOR `0x9e3779b9`; `noise = ((h & 0xffffff)/16777215)*2 - 1` | `DTradeHash`, `Hash01` |
| Price | `max(1, lround(basePrice * economyPriceMod * (1 + volatility*noise)))` | `DTrade.m` |
| Stock | `max(0, lround(baseStock * economyStockMod + noise*3))`; illegal stock `/3` and restricted `*2/3` at non-anarchy stations | `DTrade.m` |
| Quote spread | Buy and sell use the same `price`; buying lowers `stock`, selling raises it. `rebuildMarkets` resets all quotes and stock | `buy:tonnes:at:`, `sell:tonnes:at:`, `rebuildMarkets` |
| Events | Five fixed events cycle in order every 96 s; one quote is multiplied after the market is built; rebuild resets stock | `eventCatalog`, `applyActiveEvent`, `tickEvents:` |
| Start | 600 Cr, `kite` (4 t cargo, speed 178, turn 1.18) | `data/fleet.json` |
| Hulls | Kite 0/4 t, Frontier 1400/10 t, Executioner 1900/8 t, Osprey 2600/14 t, Lighter 3400/22 t, Dispatcher 5200/40 t | `data/fleet.json` |
| Upgrades | Rack 450 (+6 t), Thruster 380 (+12% speed, +6% turn), Plating 320 (+8% grip); no tech or economy requirement | `data/fleet.json` |
| Rating | Kills/bounties/contracts/profit add points: profit `max(1, gained/20)`, contract 12 or 24, bounty 16 or 8, kill 8. Thresholds `{0,8,20,40,72,120,200,320,512}` | `DTrade.m`, `DWorld.m` |
| Law | No clean/offender/fugitive tiers; heat and bounty. `scanFine = 40 + contraband tonnes*25 + heat*30`; bribe `fine+40`; `dockingFine = 35 + heat*25`; clearance `max(40,bounty)`, ×1.5 at lawful stations | `DTrade.m` |
| Contracts | Five generated offers per station (cargo, smuggle, courier, patrol, bounty), using hashed epoch/station/job ids | `boardAt:`, `DTrade.m` |

### Current Driftline market (event 0 active)

Price/stock copied from `rebuildMarkets` and the seed formula.

| Good | Drift (ind.) | Sluice (refinery) | Cinder (mining) | Helix (high tech) | Freeport (anarchy) |
|---|---|---|---|---|---|
| Food | 9/10 | 4/52 | 12/10 | 11/11 | 9/16 |
| Textiles | 14/19 | 10/24 | 14/8 | 15/13 | 14/19 |
| Liquor | 21/11 | 8/34 | 20/13 | 21/8 | 11/27 |
| Luxuries | 84/8 | 89/5 | 90/4 | 48/14 | 47/12 |
| Medicine | 36/10 | 35/6 | 37/3 | 15/19 | 42/1 |
| Minerals | 13/37 | 18/8 | 5/111 (event) | 17/8 | 12/23 |
| Alloys | 13/35 | 17/31 | 14/30 | 30/15 | 29/16 |
| Machinery | 16/21 | 55/6 | 42/5 | 37/16 | 54/8 |
| Computers | 45/11 | 71/4 | 59/2 | 19/20 | 59/2 |
| Radioactives | 29/4 | 38/9 | 25/12 | 38/2 | 37/15 |
| Firearms | 30/6 | 38/2 | 49/5 | 38/0 | 18/17 |
| Narcotics | 59/0 | 44/0 | 56/0 | 121/1 | 26/12 |

Best legal margins: computers helix 19 → sluice 71 (+52, ×3.74); luxuries
freeport 47 → cinder 90 (+43, ×1.91); machinery drift 16 → sluice 55 (+39,
×3.44); medicine helix 15 → freeport 42 (+27, ×2.80). Contraband: narcotics
freeport 26 → helix 121 (+95, ×4.65); firearms freeport 18 → cinder 49 (+31).
`bestRouteFrom:` returns the most profitable trip in the hold, including
optimal tonnes, so the route puzzle is effectively solved for the player.

Event cycle (one every 96 s, fixed order): `cinder-ore-boom` (minerals ×0.68
price, ×1.7 stock), `helix-med-shortage` (medicine ×1.55, ×0.35),
`sluice-fuel-crunch` (radioactives ×1.48, ×0.4), `freeport-smuggler-run`
(narcotics ×0.62, ×1.8), `drift-tech-expo` (computers ×1.42, ×0.45). Three
events (`med-shortage`, `fuel-crunch`, `tech-expo`) raise a sell price and cut
stock; two (`ore-boom`, `smuggler-run`) cut a buy price and raise stock. "Ore
boom" therefore reads as a supply glut rather than demand; every event is a
buy or sell signal, but the names do not all say which.

## Elite (1984, BBC Micro 6502)

### Design shape

- Eight galaxies of 256 systems, each system generated from three seeds.
- 17 market items, one market per system, eight economy types from Rich
  Industrial (0) to Poor Agricultural (7).
- Prices are generated once per system arrival from a single random byte
  (`QQ26`). The same system gives different prices on the next visit.
- Buying consumes market stock for that visit; there is no persistent
  supply/demand or player price impact, but the market is not fixed forever.
- Player starts with 100 Cr, a Cobra Mk III with 20 t cargo, front pulse laser,
  3 missiles, 7 light-years of fuel, at Lave, Clean, Harmless.
- No ship purchase in the original 6502 game: progression is equipment (cargo
  bay, weapons, defences, scanners, fuel capacity is fixed, etc.) and combat
  rank. Elite-A later added ship buying and missions.

### Market price and stock formulas

From the BBC Micro cassette source (`TT151` and `GVL`; Mark Moxon's
commentary):

```c
// price: 8-bit arithmetic, wraps at 256
byte = (base_price + (random & mask) + economy * economic_factor) & 0xFF;
displayed_credits = byte * 0.4;   // one decimal place; internal price is byte*4 tenths

// stock: 8-bit arithmetic, wraps at 256
q = (base_quantity + (random & mask) - economy * economic_factor) & 0xFF;
if (q & 0x80) stock = 0; else stock = q & 0x3F;   // 0..63
```

- `random` is one byte generated on arrival in a new system (`QQ26`), so
  `random & mask` gives a small random offset. It is the same byte for every
  item in that system visit.
- `economy` is 0..7. Negative `economic_factor` goods (food, textiles,
  radioactives, slaves, liquor, furs, minerals, gold, platinum, gems) get
  cheaper as the economy moves toward agricultural (higher values); positive
  factor goods (luxuries, narcotics, computers, machinery, alloys, firearms,
  alien items) get more expensive.
- Price uses 8-bit wrap. This is visible on Narcotics (`base 235`, `+29`): rich
  industrial can produce both ~1–40 Cr and ~94–100 Cr prices; the printed
  manual's average (114.8 Cr) does not match the wrapped code. Trust the
  formula and `QQ23`, not the manual averages, for Narcotics and Alien items.
- Availability treats `base_quantity` as an 8-bit byte, so values above 127
  are intended as negative signed offsets (Slaves 226 = -30, Furs 220, Liquor
  251, Gems 250, Alien items 192). Bit 7 set means "none available". Some
  masks wrap into a second availability band (Narcotics and Platinum show
  intermittent high stock); these are 8-bit artifacts, not tuned design.
- Alien items are forced to zero stock in `GVL` (not sold in markets); they
  can be scooped and sold.

### Market table (`QQ23`)

Raw bytes are `(base price, economic factor, unit, base quantity, mask)`.
Economy names: 0 Rich Industrial, 1 Average Industrial, 2 Poor Industrial,
3 Mainly Industrial, 4 Mainly Agricultural, 5 Rich Agricultural,
6 Average Agricultural, 7 Poor Agricultural.

The tables below compute the exact 8-bit formula over all 256 values of
`random`; price is in displayed credits, stock is tonnes/units.

### Average market price, Cr (min–max in parentheses)

| Item | Raw bytes (base, factor, unit, base qty, mask) | 0 Rich Ind. | 1 Avg Ind. | 2 Poor Ind. | 3 Mainly Ind. | 4 Mainly Ag. | 5 Rich Ag. | 6 Avg Ag. | 7 Poor Ag. |
|---|---|---|---|---|---|---|---|---|---|
| Food | `19, -2, t, 6, 0x01` | 7.8 (7.6-8.0) | 7.0 (6.8-7.2) | 6.2 (6.0-6.4) | 5.4 (5.2-5.6) | 4.6 (4.4-4.8) | 3.8 (3.6-4.0) | 3.0 (2.8-3.2) | 2.2 (2.0-2.4) |
| Textiles | `20, -1, t, 10, 0x03` | 8.6 (8.0-9.2) | 8.2 (7.6-8.8) | 7.8 (7.2-8.4) | 7.4 (6.8-8.0) | 7.0 (6.4-7.6) | 6.6 (6.0-7.2) | 6.2 (5.6-6.8) | 5.8 (5.2-6.4) |
| Radioactives | `65, -3, t, 2, 0x07` | 27.4 (26.0-28.8) | 26.2 (24.8-27.6) | 25.0 (23.6-26.4) | 23.8 (22.4-25.2) | 22.6 (21.2-24.0) | 21.4 (20.0-22.8) | 20.2 (18.8-21.6) | 19.0 (17.6-20.4) |
| Slaves | `40, -5, t, 226, 0x1F` | 22.2 (16.0-28.4) | 20.2 (14.0-26.4) | 18.2 (12.0-24.4) | 16.2 (10.0-22.4) | 14.2 (8.0-20.4) | 12.2 (6.0-18.4) | 10.2 (4.0-16.4) | 8.2 (2.0-14.4) |
| Liquor/Wines | `83, -5, t, 251, 0x0F` | 36.2 (33.2-39.2) | 34.2 (31.2-37.2) | 32.2 (29.2-35.2) | 30.2 (27.2-33.2) | 28.2 (25.2-31.2) | 26.2 (23.2-29.2) | 24.2 (21.2-27.2) | 22.2 (19.2-25.2) |
| Luxuries | `196, +8, t, 54, 0x03` | 79.0 (78.4-79.6) | 82.2 (81.6-82.8) | 85.4 (84.8-86.0) | 88.6 (88.0-89.2) | 91.8 (91.2-92.4) | 95.0 (94.4-95.6) | 98.2 (97.6-98.8) | 101.4 (100.8-102.0) |
| Narcotics | `235, +29, t, 8, 0x78` | 34.8 (1.2-100.4) | 27.2 (3.2-51.2) | 38.8 (14.8-62.8) | 50.4 (26.4-74.4) | 62.0 (38.0-86.0) | 73.6 (49.6-97.6) | 66.0 (0.4-99.6) | 58.4 (2.4-101.6) |
| Computers | `154, +14, t, 56, 0x03` | 62.2 (61.6-62.8) | 67.8 (67.2-68.4) | 73.4 (72.8-74.0) | 79.0 (78.4-79.6) | 84.6 (84.0-85.2) | 90.2 (89.6-90.8) | 95.8 (95.2-96.4) | 101.4 (100.8-102.0) |
| Machinery | `117, +6, t, 40, 0x07` | 48.2 (46.8-49.6) | 50.6 (49.2-52.0) | 53.0 (51.6-54.4) | 55.4 (54.0-56.8) | 57.8 (56.4-59.2) | 60.2 (58.8-61.6) | 62.6 (61.2-64.0) | 65.0 (63.6-66.4) |
| Alloys | `78, +1, t, 17, 0x1F` | 37.4 (31.2-43.6) | 37.8 (31.6-44.0) | 38.2 (32.0-44.4) | 38.6 (32.4-44.8) | 39.0 (32.8-45.2) | 39.4 (33.2-45.6) | 39.8 (33.6-46.0) | 40.2 (34.0-46.4) |
| Firearms | `124, +13, t, 29, 0x07` | 51.0 (49.6-52.4) | 56.2 (54.8-57.6) | 61.4 (60.0-62.8) | 66.6 (65.2-68.0) | 71.8 (70.4-73.2) | 77.0 (75.6-78.4) | 82.2 (80.8-83.6) | 87.4 (86.0-88.8) |
| Furs | `176, -9, t, 220, 0x3F` | 83.0 (70.4-95.6) | 79.4 (66.8-92.0) | 75.8 (63.2-88.4) | 72.2 (59.6-84.8) | 68.6 (56.0-81.2) | 65.0 (52.4-77.6) | 61.4 (48.8-74.0) | 57.8 (45.2-70.4) |
| Minerals | `32, -1, t, 53, 0x03` | 13.4 (12.8-14.0) | 13.0 (12.4-13.6) | 12.6 (12.0-13.2) | 12.2 (11.6-12.8) | 11.8 (11.2-12.4) | 11.4 (10.8-12.0) | 11.0 (10.4-11.6) | 10.6 (10.0-11.2) |
| Gold | `97, -1, k, 66, 0x07` | 40.2 (38.8-41.6) | 39.8 (38.4-41.2) | 39.4 (38.0-40.8) | 39.0 (37.6-40.4) | 38.6 (37.2-40.0) | 38.2 (36.8-39.6) | 37.8 (36.4-39.2) | 37.4 (36.0-38.8) |
| Platinum | `171, -2, k, 55, 0x1F` | 74.6 (68.4-80.8) | 73.8 (67.6-80.0) | 73.0 (66.8-79.2) | 72.2 (66.0-78.4) | 71.4 (65.2-77.6) | 70.6 (64.4-76.8) | 69.8 (63.6-76.0) | 69.0 (62.8-75.2) |
| Gem-Stones | `45, -1, g, 250, 0x0F` | 21.0 (18.0-24.0) | 20.6 (17.6-23.6) | 20.2 (17.2-23.2) | 19.8 (16.8-22.8) | 19.4 (16.4-22.4) | 19.0 (16.0-22.0) | 18.6 (15.6-21.6) | 18.2 (15.2-21.2) |
| Alien items | `53, +15, t, 192, 0x07` | 22.6 (21.2-24.0) | 28.6 (27.2-30.0) | 34.6 (33.2-36.0) | 40.6 (39.2-42.0) | 46.6 (45.2-48.0) | 52.6 (51.2-54.0) | 58.6 (57.2-60.0) | 64.6 (63.2-66.0) |

### Average stock (min–max in parentheses)

| Item | 0 Rich Ind. | 1 Avg Ind. | 2 Poor Ind. | 3 Mainly Ind. | 4 Mainly Ag. | 5 Rich Ag. | 6 Avg Ag. | 7 Poor Ag. |
|---|---|---|---|---|---|---|---|---|
| Food | 6.5 (6-7) | 8.5 (8-9) | 10.5 (10-11) | 12.5 (12-13) | 14.5 (14-15) | 16.5 (16-17) | 18.5 (18-19) | 20.5 (20-21) |
| Textiles | 11.5 (10-13) | 12.5 (11-14) | 13.5 (12-15) | 14.5 (13-16) | 15.5 (14-17) | 16.5 (15-18) | 17.5 (16-19) | 18.5 (17-20) |
| Radioactives | 5.5 (2-9) | 8.5 (5-12) | 11.5 (8-15) | 14.5 (11-18) | 17.5 (14-21) | 20.5 (17-24) | 23.5 (20-27) | 26.5 (23-30) |
| Slaves | 0.0 (0-1) | 0.7 (0-6) | 2.1 (0-11) | 4.2 (0-16) | 7.2 (0-21) | 11.0 (0-26) | 15.5 (0-31) | 20.5 (5-36) |
| Liquor/Wines | 3.4 (0-10) | 7.5 (0-15) | 12.5 (5-20) | 17.5 (10-25) | 22.5 (15-30) | 27.5 (20-35) | 32.5 (25-40) | 37.5 (30-45) |
| Luxuries | 55.5 (54-57) | 47.5 (46-49) | 39.5 (38-41) | 31.5 (30-33) | 23.5 (22-25) | 15.5 (14-17) | 7.5 (6-9) | 0.2 (0-1) |
| Narcotics | 28.0 (0-56) | 21.4 (0-59) | 17.4 (0-62) | 7.9 (0-41) | 1.0 (0-12) | 7.4 (0-63) | 13.1 (0-58) | 20.3 (0-61) |
| Computers | 57.5 (56-59) | 43.5 (42-45) | 29.5 (28-31) | 15.5 (14-17) | 1.5 (0-3) | 0.0 (0-0) | 0.0 (0-0) | 0.0 (0-0) |
| Machinery | 43.5 (40-47) | 37.5 (34-41) | 31.5 (28-35) | 25.5 (22-29) | 19.5 (16-23) | 13.5 (10-17) | 7.5 (4-11) | 1.9 (0-5) |
| Alloys | 32.5 (17-48) | 31.5 (16-47) | 30.5 (15-46) | 29.5 (14-45) | 28.5 (13-44) | 27.5 (12-43) | 26.5 (11-42) | 25.5 (10-41) |
| Firearms | 32.5 (29-36) | 19.5 (16-23) | 6.5 (3-10) | 0.0 (0-0) | 0.0 (0-0) | 0.0 (0-0) | 0.0 (0-0) | 0.0 (0-0) |
| Furs | 5.9 (0-27) | 10.4 (0-36) | 16.2 (0-45) | 23.2 (0-54) | 31.5 (0-63) | 31.5 (0-63) | 31.5 (0-63) | 31.5 (0-63) |
| Minerals | 54.5 (53-56) | 55.5 (54-57) | 56.5 (55-58) | 57.5 (56-59) | 58.5 (57-60) | 59.5 (58-61) | 60.5 (59-62) | 61.5 (60-63) |
| Gold | 5.5 (2-9) | 6.5 (3-10) | 7.5 (4-11) | 8.5 (5-12) | 9.5 (6-13) | 10.5 (7-14) | 11.5 (8-15) | 12.5 (9-16) |
| Platinum | 24.5 (0-63) | 22.5 (0-63) | 20.5 (0-63) | 18.5 (0-63) | 16.5 (0-63) | 16.5 (1-32) | 18.5 (3-34) | 20.5 (5-36) |
| Gem-Stones | 2.8 (0-9) | 3.4 (0-10) | 4.1 (0-11) | 4.9 (0-12) | 5.7 (0-13) | 6.6 (0-14) | 7.5 (0-15) | 8.5 (1-16) |
| Alien items | 0 (0-0) | 0 (0-0) | 0 (0-0) | 0 (0-0) | 0 (0-0) | 0 (0-0) | 0 (0-0) | 0 (0-0) |

### Trade structure and margins

Using average prices and where stock can be nonzero:

| Good | Buy economy | Avg buy | Sell economy | Avg sell | Avg margin | Max possible margin |
|---|---|---|---|---|---|---|
| Food | 7 Poor Ag. | 2.2 | 0 Rich Ind. | 7.8 | 5.6 | 6.0 |
| Textiles | 7 | 5.8 | 0 | 8.6 | 2.8 | 4.0 |
| Radioactives | 7 | 19.0 | 0 | 27.4 | 8.4 | 11.2 |
| Slaves (illegal) | 7 | 8.2 | 0 | 22.2 | 14.0 | 26.4 |
| Liquor/Wines | 7 | 22.2 | 0 | 36.2 | 14.0 | 20.0 |
| Luxuries | 0 | 79.0 | 7 | 101.4 | 22.4 | 23.6 |
| Narcotics (illegal) | 1 | 27.2 | 5 | 73.6 | 46.4 | 101.2 (wrap) |
| Computers | 0 | 62.2 | 7 | 101.4 | 39.2 | 40.4 |
| Machinery | 0 | 48.2 | 7 | 65.0 | 16.8 | 19.6 |
| Alloys | 0 | 37.4 | 7 | 40.2 | 2.8 | 15.2 |
| Firearms (illegal) | 0 | 51.0 | 7 | 87.4 | 36.4 | 39.2 |
| Furs | 7 | 57.8 | 0 | 83.0 | 25.2 | 50.4 |
| Minerals | 7 | 10.6 | 0 | 13.4 | 2.8 | 4.0 |
| Gold | 7 | 37.4 | 0 | 40.2 | 2.8 | 5.6 |
| Platinum | 7 | 69.0 | 0 | 74.6 | 5.6 | 18.0 |
| Gem-Stones | 7 | 18.2 | 0 | 21.0 | 2.8 | 8.8 |
| Alien items | — | — | — | — | — | not sold in markets |

- Legal return on cost peaks at Computers: 39.2 Cr profit on a 62.2 Cr buy
  (~63%), then Furs ~44%, Luxuries ~28%, Machinery ~35%. Illegal Firearms and
  Slaves are similar or better; Narcotics has the 8-bit wrap outliers.
- Low-mask goods (Food, Textiles, Minerals, Computers, Luxuries, Gold) barely
  vary per system; high-mask goods (Furs, Slaves, Narcotics, Alloys) swing
  widely. High-value goods have larger absolute swings but small relative
  ranges except the wrapped Narcotics prices.
- Illegal goods (Slaves, Narcotics, Firearms) are marked only by legality;
  they are stocked according to the same price/stock formulas. Slaves appear
  overwhelmingly in agricultural economies; Firearms only in industrial
  economies with stock; Narcotics availability is distorted by 8-bit wrap.
- The printed manual's printed averages are a quick reference, but the actual
  code differs on the overflow items; the tables above match the code.
- Stock limits each visit: you can buy only the available quantity, so a rich
  route needs cargo space and multiple visits; markets reroll on arrival.

### System generation and gating

From `TT24` (`generating_system_data`):

- Economy (3 bits from `s0_hi` bits 0-2): 0/5 Rich, 1/6 Average, 2/7 Poor;
  bit 2 selects Industrial (0) or Agricultural (1). If government is Anarchy
  or Feudal, bit 1 is forced set so the system cannot be Rich.
- Government (3 bits from `s1_lo` bits 3-5): 0 Anarchy, 1 Feudal,
  2 Multi-government, 3 Dictatorship, 4 Communist, 5 Confederacy,
  6 Democracy, 7 Corporate State.
- Tech level: `flipped_economy + (s1_hi & 3) + ceil(government/2)` where
  `flipped_economy = 7 - economy` (3-bit complement). Stored range 0-14;
  displayed as 1-15. Higher tech means better stocked equipment.
- Population: `(tech*4) + economy + government + 1` in tenths of billions
  (0.1-7.1 billion).
- Productivity: `(flipped_economy + 3) * (government + 4) * population * 8`
  in millions of credits (96-62480).
- Equipment availability is gated by tech level: e.g. missiles and fuel at
  most stations, ECM at tech 2, Pulse Laser 3, Beam Laser 4, Fuel Scoops 5,
  Escape Capsule 6, Energy Bomb 7, Extra Energy Unit 8, Docking Computer 9,
  Galactic Hyperdrive/Mining Laser 10, Military Laser 10. Some prices and
  tech thresholds vary slightly between ports and versions.
- Government also controls danger: Anarchy/Feudal systems are where pirates
  and illegal trade cluster; democracy/corporate systems are safer and more
  lawful.

### Start, fuel, equipment, ranks

Manual/BBC Micro baseline; other 8-bit ports vary by a few credits:

| Item | Cost (Cr) | Notes |
|---|---|---|
| Starting state | 100 in cash | Cobra Mk III, 20 t cargo, front pulse laser, 3 missiles, 7 LY fuel, Lave, Clean, Harmless |
| Fuel | ~2/light-year | 7 LY tank (~14 Cr full); fuel scoops allow skimming a sun; no fuel means no hyperspace |
| Missile | 30 | up to 4 |
| Large Cargo Bay | 400 | 20 t → 35 t; the main early progression purchase |
| ECM System | 600 | tech 2 |
| Pulse Laser | 400 | tech 3 |
| Beam Laser | 1000 | tech 4 |
| Fuel Scoops | 525 | tech 5 |
| Escape Capsule | 1000 | tech 6 |
| Energy Bomb | 900 | tech 7 |
| Extra Energy Unit | 1500 | tech 8 |
| Docking Computer | 1500 | tech 9 |
| Galactic Hyperdrive | 5000 | tech 10; next galaxy |
| Mining Laser | 800 | tech 10 |
| Military Laser | 6000 | tech 10; stronger laser |

- Combat rank in the 6502 versions tracks kills: Harmless 0, Mostly Harmless
  8, Poor 16, Average 32, Above Average 64, Competent 128, Dangerous 512,
  Deadly 2560, Elite 6400. NES lowered the early thresholds (2, 8, 24, 44,
  130). Frontier/FFE and other variants use different thresholds and separate
  trade/exploration ranks in later games.
- "Right On Commander!" appears every 256 kills (at 128, 384, ...), giving
  the long Elite grind periodic feedback.
- Missions in the 6502 release are sparse scripted events (Constrictor,
  Thargoid Plans, Trumbles); there is no job board or passenger market.
  Frontier and Elite Dangerous added mission boards, passengers, and
  reputation.

### Legal status and contraband

- `BAD` computes contraband load as
  `(slaves + narcotics) * 2 + firearms` tonnes.
- On launch, `FIST` (legal status) is set to at least that value. `FIST`
  below 1 is Clean, 1-49 is Offender, 50+ is Fugitive. Thus 25 t of
  slaves/narcotics, or 50 t of firearms in the hold, makes a launch Fugitive.
- Carrying contraband mainly matters when police/patrols are near; a clean
  commander can still buy illegal cargo at stations, it just cannot leave
  with it without risk.
- Further crimes (attacking police/station) raise `FIST`; hyperspace travel
  reduces it over time, and rescue/escape resets it. Being scanned while
  carrying contraband can force jettison or combat.
- Original Elite has no separate "heat" stat; status is one byte, so the
  player can read it directly on the status screen.

### Why the original worked

1. **Readable comparative advantage.** Eight economy types make it obvious
   why agricultural systems sell cheap food/furs/liquor and industrial systems
   sell cheap computers/machinery; the system screen names the economy and
   government.
2. **Rerolled visits, not fixed spreadsheets.** A route is not a permanent
   money printer: prices and stock reroll on every arrival, so the skill is
   finding good systems and judging the current market, not memorizing a
   static route.
3. **Risk premium.** Illegal goods pay more and are naturally concentrated
   in poor/agrarian or industrial systems, but carry legal status risk;
   pirates and police tie the market to the flight game.
4. **Real sinks and gates.** Fuel costs, cargo bay, equipment prices and
   tech-level availability turn trade profits into range, survivability and
   firepower. A bigger hold is the main early goal.
5. **Small numeric range, strong long game.** Prices are half-byte-ish
   (0.4 Cr steps), cargo is tonnes, and the top rank is 6400 kills, but the
   equipment ladder and 8 galaxies give the tiny market longevity.

Weaknesses to avoid copying: no dynamic supply/demand or price impact;
static stock within a visit; rank only from kills in the base game; no ship
purchase in the original 6502 release; 8-bit wraparound creates unintended
outliers (Narcotics, Platinum, Alien items) rather than deliberate balance;
most systems quickly become interchangeable once prices are known.

## Frontier: Elite II (1993) and First Encounters (1995)

Frontier kept the commodity-market core but moved toward a simulated economy:

- Market prices change with in-game time (daily price updates at midnight in
  Frontier: Elite II are the commonly documented rule) rather than only on
  arrival; waiting costs money through accommodation fees.
- System data shows imports/exports and illegal goods, making trade planning
  part of navigation rather than only in-station price sheets.
- The commodity list expanded well beyond 17 items (roughly twenty-plus in
  the FE2 trading guides, including food, machinery, industrial parts, gems,
  metals, weapons, and illegal goods).
- Ship purchase, outfitting, mission/passenger boards and bulletin boards
  turned trading into a capital ladder and a career alongside combat.
- First Encounters carried the same framework into a larger, more
  faction-heavy galaxy with a notorious buggy launch.

Takeaway for Driftline: the next step after "Elite's formula in space" is not
more commodities; it is persistent/risky time, visible imports/exports, and
sinks that make capital matter.

## Elite Dangerous (2014-)

Elite Dangerous is the modern reference for a large, simulated market:

- Ten economy types (Extraction, Refinery, Industrial, High Tech,
  Agriculture, Terraforming, Tourism, Service, Military, Colony), each with
  import/export preferences; system states/statuses (Boom, Bust, Lockdown,
  Civil War, War, Expansion, Outbreak, Famine, Election, Pirate Attack, etc.)
  shift demand and supply.
- The station market shows galactic average, supply/demand bars and price
  bands; prices are affected by supply/demand, station state and bulk-sale
  tax; black markets and illegal commodities carry fines/bounties.
- Rare goods sell for more the farther they are from their source (distance-
  scaled returns up to roughly 200 LY), giving long-haul routes a purpose.
- Commodity categories include Chemicals (Explosives, Hydrogen Fuel,
  Pesticides, Water), Consumer Items (Clothing, Consumer Technology, Domestic
  Appliances, Evacuation Shelter, Survival Equipment), Foods, Industrial
  Materials, Legal Drugs, Machinery, Medicines, Metals, Minerals, Salvage,
  Slavery, Technology, Weapons and others; examples from archived data:
  Explosives ~190 Cr average buy / 258 sell, Hydrogen Fuel ~95/93,
  Pesticides ~102/203, Water ~25/175, Consumer Technology ~6520/7094,
  Clothing ~199/331, Domestic Appliances ~393/566.
- Progression: Sidewinder start (originally 100 Cr, later guides commonly
  cite 1000 Cr; rebuy is 5% of ship+module value), ships from Hauler
  (~52.7k) and Cobra Mk III (~349.7k) up to Type-9 (~76M), plus Engineering,
  ranks for Combat/Trade/Exploration (Elite I-V beyond Elite) and superpower
  ranks that gate ships and permits.
- The import/export matrix (e.g. Extraction exports minerals/metals/H2 fuel
  and imports consumer items/food/explosives; Refinery exports metals/
  industrial materials; Industrial exports machinery/consumer items; High
  Tech exports technology/consumer tech; Agriculture exports food/textiles;
  Military exports robotics/advanced catalysers/non-lethal weapons) is the
  modern equivalent of Elite's eight-economy table.

Takeaway: if Driftline grows its market later, the cleanest additions are
import/export visibility, station states that move more than one quote, and
a separate trade/combat/exploration progression rather than a single rank.

## Gaps and suggested work for Driftline

Ordered by leverage; adjust through shared rules, not per-item exceptions.

1. **Make prices/stock reroll with time or arrival.** `DTradeHash` currently
   uses only seed/station/commodity, so every save sees the same five
   markets. Salt with an epoch/arrival counter (or eventEpoch) and add
   volatility on stock as well as price. This alone restores Elite's core
   "check the market each visit" loop and makes `bestRouteFrom:` a snapshot
   rather than a permanent answer.
2. **Stop exposing the perfect route.** `bestRouteFrom:`/`spreadHintAt:`
   computes the best legal buy/sell pair, tonnes and trip profit for every
   station. Either hide it behind broker intel/crew, show only current-station
   prices, or expose buy/sell direction without exact profit. In Elite the
   player reads the system economy and then discovers the market on docking.
3. **Add supply/demand response.** No price currently responds to player
   trades or time; stock only depletes and resets at rebuild. A shared rule
   such as a per-epoch moving reference price or a stock-pressure term
   (price rises as stock falls, falls as stock rises) would stop
   buy-all/sell-all loops and make multiple trips and routes matter.
4. **Add a bid/ask spread or fee.** `sell` uses the same `quote.price` as
   `buy`, so buy-then-sell at one station is free and every quote is a clean
   two-sided market. A small spread (or docking/transaction fee) gives
   trading a cost and makes route choice real without needing hard-coded
   exceptions.
5. **Rebalance arbitrary margins against the progression curve.** With
   event 0, legal Computers return +52 on a 19 Cr buy (×3.74), Machinery
   +39 on 16 (×3.44), versus Elite's legal peak around +39 on 62 (×1.63)
   and most legal goods at ×1.3-1.5. The current economy modifiers are very
   strong in both directions (High Tech computers price ×0.46, refinery
   ×1.46). Either bring paired modifiers closer (e.g. ×0.6-0.7 vs ×1.2-1.3
   for big-ticket goods) or accept arcade margins and add strong sinks
   (fuel/maintenance/upgrades) so 600 Cr does not snowball through 1400 Cr
   hulls too quickly. Compare margin on cost and time-to-hull, not just
   absolute credits.
6. **Fix events and make them readable.** The event order and duration are
   fixed (5 events, 96 s each) and the event rumor reveals them. Randomize
   order/duration, allow state-driven events to affect demand (sell price)
   as well as supply, and make names match direction: `ore boom` currently
   cuts minerals price at Cinder and raises stock (supply glut), while
   `smuggler run` cuts narcotics price at Freeport (cheap buy). Four events
   change only one quote; aim for an event to open a new route or change a
   station's role, not merely deepen the existing best route.
7. **Give legality consequences beyond stock penalties.** Illegal goods only
   get stock `/3` at lawful stations; there is no clean/offender/fugitive
   scale and selling contraband at lawful stations is unrestricted. Use
   Elite's launch-based contraband score (`(slaves + narcotics)*2 +
   firearms`, with clear thresholds) or tie Driftline's heat/bounty/scan
   system to carrying at launch; show the status name on HUD and make
   clearance meaningful. Note Driftline's existing fines are generous:
   `scanFine = 40 + contraband*25 + heat*30`, bribe +40, docking fine
   35+heat*25, clearance `max(40,bounty)` ×1.5 lawful; compare those to
   expected contraband profits (+95/t narcotics) before tuning.
8. **Add tech/economy/rank gating to hulls and upgrades.** `fleet.json` has
   no tech level or availability; any station with the UI can sell every
   hull. Elite gates equipment by system tech level and makes the 400 Cr
   cargo bay the natural first goal. A simple shared gate (tech/economy/
   station type or rating tier) would make station choice matter as much as
   price and stop every outpost being a full dealership.
9. **Add fuel/range or operating costs.** Driftline currently has no fuel
   mechanic (only a "fuel crunch" event name); travel cost is only risk and
   time. Elite's ~2 Cr/LY with a 7 LY tank forces route planning and makes
   fuel scoops/ships trade meaningful. If arcade flight should stay free,
   use distance-based docking/maintenance fees instead; use the existing
   distance between stations.
10. **Broaden the commodity ladder.** 12 goods with base prices 8-64 and
    only 2 illegal types is compressed compared with Elite's 17 items and
    19-235 price range (and ED's dozens). Add a few low-value bulk goods and
    high-value goods with different masks/volatility and distinct illegal
    items (Elite's Slaves/Firearms/Narcotics split gives 3 risk profiles),
    so early cargo is about volume and later cargo about capital and risk.
11. **Calibrate rating and contracts.** Driftline reaches Elite at 512
    rating points; profit adds `max(1, gained/20)`, so roughly 10k profit or
    43 ordinary contracts can reach Elite, versus 6400 kills in original
    Elite. If rank is meant to be a long-term title, scale thresholds or
    split Combat/Trade/Exploration tracks (ED's model) so trade profit does
    not trivially buy the combat prestige. Keep contract payouts and rating
    connected to risk (smuggle/bounty > cargo/courier).

### Concrete Driftline numbers worth preserving for balance tests

- Pricing inputs: food 8/28/0.18, textiles 12/22/0.16, liquor 18/16/0.22,
  luxuries 55/8/0.28, medicine 32/12/0.20, minerals 14/26/0.20, alloys
  22/18/0.17, machinery 36/12/0.19, computers 48/10/0.24, radioactives
  42/9/0.26, firearms 38/8/0.30, narcotics 64/5/0.40
  (basePrice/baseStock/volatility).
- Economy modifiers are in `data/trade/economies.json` (refinery,
  industrial, mining, highTech, anarchy); station seeds 17, 41, 73, 108, 151.
- Hull costs 0, 1400, 1900, 2600, 3400, 5200; capacities 4, 10, 8, 14, 22,
  40 t; upgrades 320-450; starting cash 600.
- Any rebalance should be checked against the seeded quote table above for
  event 0 and then the other four events, plus a run with the event cycle
  advanced so no route relies on event 0.

## Sources and confidence

- Elite 1984 formulas, `QQ23`, availability, system generation, rank and legal
  status: Mark Moxon's Elite on the 6502 source commentary:
  [market prices](https://elite.bbcelite.com/deep_dives/market_item_prices_and_availability.html),
  [QQ23 table](https://elite.bbcelite.com/cassette/main/variable/qq23.html),
  [generating system data](https://elite.bbcelite.com/deep_dives/generating_system_data.html),
  [GVL availability](https://elite.bbcelite.com/cassette/main/subroutine/gvl.html),
  [BAD contraband/legal status](https://elite.bbcelite.com/apple/all/elite_f.html),
  [combat rank](https://elite.bbcelite.com/deep_dives/combat_rank.html).
  High confidence: these were read directly from source/commentary.
- Starting state, equipment prices/tech levels and manual averages: BBC
  Micro Elite manual scan at
  [8bs.com](https://8bs.com/othrdnld/manuals/game/Elite-manual-scan.pdf) and
  [World of Spectrum copy](https://worldofspectrum.org/pub/sinclair/games-info/e/Elite(Acorn).pdf).
  Medium high confidence: manual values vary by port; fuel ~2 Cr/LY is widely
  reported (e.g. [C64-Wiki](https://www.c64-wiki.com/wiki/Elite)) rather than
  read from `TT151`.
- Rank threshold cross-checks:
  [jades.org](http://www.jades.org/combratc.htm),
  [AFE FAQ](https://wiki.alioth.net/index.php/AFE_FAQ9); the BBC source above
  is authoritative for the 8/16/32/64/128/512/2560/6400 table and the NES
  variants.
- Frontier: Elite II trading guide (daily prices, accommodation fees, system
  imports/exports):
  [GameFAQs trading guide](https://gamefaqs.gamespot.com/pc/565099-frontier-elite-ii/faqs/80509/trading).
  Medium confidence: community guide, not source; treat exact daily rules as
  version-dependent.
- Elite Dangerous trade/economy:
  [newp.io trade matrix](https://newp.io/trade),
  [ED Field Manual trade](https://edfieldmanual.com/wiki/Trade),
  [archived commodity list](https://elitedangerous-archive.fandom.com/wiki/Commodities),
  [RPS guide](https://www.rockpapershotgun.com/elite-dangerous-guide).
  Medium confidence: ED changes over updates; commodity prices/examples are
  snapshots, not current live values.
- Driftline: read from `origin/qa/driftline-economy-loop` at b526e6bf
  (`games/driftline/game/DTrade.m`, `DWorld.m`, `data/trade/*.json`,
  `data/fleet.json`, `ARCHITECTURE.md`). High confidence: all Driftline
  tables were computed by emulating `DTradeHash`, `Hash01`, `lroundf`, the
  legality penalties and event 0.
