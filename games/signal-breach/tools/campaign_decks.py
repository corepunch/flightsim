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
 Deck('flooded-maintenance','05 · The Sump','Prime the intake, staff the relay and restore the east gauge. Clear the dewatering bay, prime return, and reach the dry lock.','sump',
      (), '', 0, 'A',
      (('B','use','Prime the intake'),('D','rally','Crew the filter relay'),('E','use','Restart the east gauge'),('F','secure','Clear the dewatering bay'),('H','use','Prime the return pump'),('A','extract','Reach the dry lock')),
      'B/crawler/- C/skitter/- D/crawler/B E/skitter/D F/titan/E G/crawler/F H/skitter/H I/crawler/I',(25,35)),
 Deck('quarantine-infirmary','06 · Quarantine Ward','Restore triage and isolation. Clear the observation ward of its charged sentry, muster at surgery, restore emergency power and return through decontamination.','infirmary',
      (), '', 0, 'A',
      (('B','use','Restore triage'),('D','use','Restore isolation'),('F','secure','Clear the observation ward'),('H','rally','Muster at surgery'),('E','use','Restore emergency power'),('A','extract','Reach decontamination')),
      'B/crawler/- C/skitter/- D/crawler/B I/skitter/D F/prism/- H/crawler/F E/skitter/H G/crawler/E',(25,40)),
 Deck('memory-archive','07 · The Archive','Recover the index. Secure the raised memory vault, retrieve its cold backup, clear the transfer bay, muster a data crew and reach the courier lock.','archive',
      (), '', 0, 'A',
      (('B','use','Recover the index'),('D','secure','Secure the memory vault'),('F','use','Retrieve the cold backup'),('G','secure','Clear the transfer bay'),('J','rally','Crew the courier dispatch'),('H','extract','Reach the courier lock')),
      'B/crawler/- C/skitter/B D/prism/- E/crawler/D F/skitter/D G/titan/F I/crawler/B J/skitter/G H/crawler/G',(30,45)),
 Deck('vector-control','08 · Vector Interchange','The Archive records identify a false beacon at the transit interchange. Cut the amplifier, clear the Lantern guarding the array, and hold the junction with two marines. Board the service lift. Lanterns can improve nearby ranged attacks; move away from visible duct mouths.','vector',
      (), '', 0, 'A',
      (('B','use','Decode the false vector'),('D','use','Isolate the relay'),('E','use','Cut amplifier power'),('F','secure','Clear the Lantern at the array'),('G','rally','Hold the junction: two marines'),('H','extract','Board the service lift')),
      'B/crawler/- C/skitter/B D/crawler/C E/skitter/D F/lantern/E I/crawler/B G/skitter/F H/crawler/G',(35,45)),
 Deck('outer-habitat','09 · Outer Habitat','Restore power to the residential ring. Isolate the bus, then cross the raised sun deck or take the lower water-service bypass to the coupler. Start reserve power, secure the atmosphere watch, muster two marines and reach the storm shelter. Amber duct frames mark finite enemy arrivals.','habitat',
      (), '', 0, 'A',
      (('B','use','Isolate the habitat bus'),('E','use','Reset the ring coupler'),('F','use','Start reserve power'),('G','secure','Clear atmosphere watch'),('J','rally','Muster two at atmosphere watch'),('H','extract','Reach the storm shelter')),
      'B/crawler/- C/skitter/B D/crawler/B E/crawler/E F/skitter/F G/lantern/F H/crawler/G',(35,45)),

)
