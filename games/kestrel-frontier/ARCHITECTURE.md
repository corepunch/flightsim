# Kestrel Frontier

[KestrelFrontierRegister](game/GMain.m) registers the flight module. The
[campaign](campaign/campaign.json) orders its twenty missions. [STORY.md](../../STORY.md)
describes their story, briefings, and debriefs.

## Free Flight

The main menu's **Free Flight** button lists the levels in the campaign's
`freeFlights` field. [Ash Patrol](levels/free-ash-patrol.json) follows the
beacons around Hearth Station. [Ore Convoy](levels/free-ore-convoy.json)
follows the hauler Cinder to Reach Relay. Both use the [Kite](data/ships/kite.json).

Launch either by name with `+map free-ash-patrol` or `+map free-ore-convoy`.
[CampaignHost](../../sources/app/CampaignHost.m) starts Free Flight through `startFreeFlight:`
and returns to its menu when the flight ends. The headless suite checks
registration, flight data, and asset references in `CheckKestrelFreeFlights`.

Space sorties cast hull shadows with the flight stencil volumes in
[FlightShadowPass](../../sources/render/FlightShadow.m). The SceneKit frame
still draws the sky, cockpit, effects and HUD. A terrain level, including
Crosswind sorties that build on this campaign, keeps the directional shadow map.
