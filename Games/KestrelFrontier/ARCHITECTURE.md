# Kestrel Frontier

[KestrelFrontierRegister](Game/GMain.m) registers the flight module. The
[campaign](Campaign/campaign.json) orders its twenty missions. [STORY.md](../../STORY.md)
describes their story, briefings, and debriefs.

## Free Flight

The main menu's **Free Flight** button lists the levels in the campaign's
`freeFlights` field. [Ash Patrol](Levels/free-ash-patrol.json) follows the
beacons around Hearth Station. [Ore Convoy](Levels/free-ore-convoy.json)
follows the hauler Cinder to Reach Relay. Both use the [Kite](Data/Ships/kite.json).

Launch either by name with `+map free-ash-patrol` or `+map free-ore-convoy`.
[CampaignHost](../../Sources/App/CampaignHost.m) starts Free Flight through `startFreeFlight:`
and returns to its menu when the flight ends. The headless suite checks
registration, flight data, and asset references in `CheckKestrelFreeFlights`.
