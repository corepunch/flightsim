"""Signal Breach's original station campaign: authored topology, mission beats and inhabitants.

A letter is a room, not a sector to be generated at random. Each adjacent letter pair
in a link string opens that shared corridor. A period leaves an unbuilt bay. Encounter
entries are room / role / room that warns the nest; '-' means already on the board.
"""
from dataclasses import dataclass
from pathlib import Path
import json

ROLES = tuple(json.loads((Path(__file__).resolve().parents[1]/'config/balance.json').read_text())['enemies'])

@dataclass(frozen=True)
class Deck:
    key: str
    title: str
    brief: str
    scheme: str
    rooms: tuple
    links: str
    pitch: int
    start: str
    goals: tuple  # room, action, HUD label, optional gate role
    foes: str
    minutes: tuple  # design target, not a timed playtest

DECKS = (
 Deck('freight-transfer','03 · Dead Freight','Recover the cargo manifest. Muster a loading crew at the crane and reach the tug.','freight',
      ('ABC.','DEFG','.HIJ'), 'ABC ADE BEF CF FG EH FI GJ HIJ', 12,'A',
      (('C','use','Read the manifest'),('H','rally','Crew the crane: two marines'),('J','extract','Board the tug')),
      'B/skitter/- E/sentry/B F/sentry/C H/skitter/F I/sentry/I', (15,20)),
 Deck('thermal-plant','04 · Thermal Debt','Bleed the cold feed, take the furnace from its armored guard and staff the return manifold. Exit by the spillway.','thermal',
      (), '', 0, 'E',
      (('B','use','Bleed the cold feed'),('I','secure','Defeat the Titan'),('F','rally','Crew the return manifold'),('D','extract','Reach the spillway')),
      'A/crawler/- H/crawler/B I/titan/B F/skitter/I C/crawler/B J/skitter/F G/crawler/G',(20,30)),
)
