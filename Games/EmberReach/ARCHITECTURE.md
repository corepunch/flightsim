# Ember Reach

Ember Reach is a two-mission space combat campaign about a mining militia
defending Hearth Station and its ore shipments. It exercises the flight
engine's support for a game defined entirely in data.

[game.json](game.json) selects Kestrel Frontier as the base for its flight
module, packages, ship models, and portrait art. Ember Reach supplies its own
[ship tuning](Data/Ships), [rules](Data/rules.json), [cast](Story/characters.json),
[briefing rooms](Story/rooms.json), and [string catalogs](Strings).

[Campaign/campaign.json](Campaign/campaign.json) orders
[Ash Patrol](Levels/01-ash-patrol.json), a beacon patrol interrupted by raiders,
and [Ore Convoy](Levels/02-ore-convoy.json), an escort for the hauler Cinder.

`make macos GAME=EmberReach` builds the macOS app with Ember Reach selected
at startup. The headless suite's `CheckOtherGames` in
[UnitChecks.m](../../Tools/UnitChecks.m) verifies that its campaign levels,
ships, and objectives resolve.
