# Elevated station access

Market, Central and Depot each have four street stair mouths, two continuous
side landings and two guarded upper flights to the side platforms. The fitter
uses the actual portal positions without moving any footings or tracks.
Central reverses the upper flight. All station names, train routes, road
surfaces and ground-level PWN transit destinations are unchanged.

`RailWalkway.m` uses each rendered lower riser and upper tread, not an
invisible sloped deck. Shared boundaries between patches are open only where
the rendered floors meet. The exterior rim tests the body radius and handrail
thickness. A ground walker below a station stays on the street; a car never
sees a pedestrian support. Train dwell, boarding, fares and NPC platform
itineraries are out of scope. An on-foot checkpoint above the street is
strictly validated against the physical tread or platform before cold restore.

Reproduce with a normal Harbor city cook, then:

```sh
make -f games/harbor-district/tests/Checks.mk review=MarketRailAccessReview build/HarborChecks/Reviews/MarketRailAccessReview/review
build/HarborChecks/Reviews/MarketRailAccessReview/review games/harbor-district/data/maps/smena
```

The check drives real game input up and down all twelve entrances, checks
the actual rendered tread/overhead/handrail geometry, attempts to walk onto
each track, verifies the ground and vehicle layers underneath, and cold
resumes from each station. The paired fit audit separately checks that the
geometry outside the fitted station landings and the cooked road/traffic/
pedestrian data stay unchanged.

## Before the gameplay pass

The Market station had four real street stairs that stopped at the old
y=4.66 mezzanine, 3.06 m below the y=7.72 platforms. The old mezzanine's
center crossing under the girder had only 1.11 m headroom. It was never
a playable station. The original Market pilot corrected its **physical rendered geometry**,
not the player collision or NPC route graph. The geometry-only pilot is recorded in
[run 51507669384](https://github.com/corepunch/flightsim/actions/runs/51507669384).
