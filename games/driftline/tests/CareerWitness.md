# Native career and ledger regression

The economy records acquisition price per commodity unit, in arrival order, for
each ship. A sale or contract delivery consumes that FIFO lot once. Market
credits and stock use the actual local quote, and realized trade margin is the
sale proceeds less the actual price of the sold units. Cargo delivery margin is
the reward less the recorded cargo cost; contract experience remains a separate
mission reward. The profit statistic is a realized trade/contract margin, not an
accounting balance including repairs, ship purchases or abandoned cargo.

Save files retain the existing `holds` quantities and add optional
`cargoUnitCosts` with ship/commodity → array of prices. Older files and malformed
receipt rows retain the cargo quantity with unknown (`null`) costs, never a
guessed galactic average. A sale including unknown costs cannot establish a
positive margin or corresponding trade rank; known losses are still recorded.
Real salvaged cargo is explicitly acquired at zero. Ship changes, partial lots,
delivery, confiscation and recovery retain or clear the same receipts as the
cargo. A jettisoned canister carries its original receipts and must leave the
22m scoop radius (24m separation for rearming) before being scooped again.

Only one typed service panel exists at a time; the HUD and Confirm use the same
nearest/priority terminal resolution. Back/Market closes before any other
transaction; Help consumes its toggle frame. The actual state is saved through
the ordinary last-safe-dock career save.

```sh
make -j "$(getconf _NPROCESSORS_ONLN)" -f games/driftline/tests/CareerWitness.mk witness
```

The native witness runs real Objective-C `DTrade` / `DWorld` on the checked-in
IBSP, ship fits and station data. It covers isolated ledger and customs boundary
fixtures, then a separate stock career through physical walking and flight
input, actual market/job modal controls, route/portal landing and two new-world
JSON reloads. The isolated customs fixture uses explicit starting poses only for
its boundary tests; the career route never writes the player or craft pose
directly. The temporary save is not an existing player save. Private crew or art
packs are not required.
