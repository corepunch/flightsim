"""Source checks for the interior duty graph. Native BSP + production DWorld
witness is authoritative for actual traversability and playback, not these
schema checks."""
import json, unittest, math
from pathlib import Path
GAME=Path(__file__).resolve().parents[1]
class CrewDutyTests(unittest.TestCase):
    def test_graph_roles_are_connected_and_spots_exclusively_owned(self):
        doc=json.loads((GAME/'maps/crew-shifts.json').read_text()); self.assertEqual(doc['version'],1)
        self.assertEqual(set(doc['interiors']),{'ship','drift','freeport','helix','sluice','cinder'})
        roles=set();tasks=set()
        localized=json.loads((GAME/'strings/en.json').read_text())['strings']
        for interior,spec in doc['interiors'].items():
            posts=spec['posts']; graph={k:set() for k in posts}; owned=set()
            for k,post in posts.items():
                self.assertEqual(len(post['pos']),3);self.assertTrue(all(math.isfinite(x) for x in post['pos']));self.assertTrue(post['room'])
            for a,b in spec['links']:
                self.assertIn(a,posts);self.assertIn(b,posts);self.assertNotEqual(a,b);graph[a].add(b);graph[b].add(a)
                self.assertLessEqual(math.dist(posts[a]['pos'],posts[b]['pos']),18.1)
            ids=set()
            for actor in spec['crew']:
                self.assertNotIn(actor['id'],ids);ids.add(actor['id']);roles.add(actor['role'])
                self.assertEqual(len(actor['goals']),len(actor['wait']));self.assertGreaterEqual(min(actor['wait']),1)
                self.assertFalse(owned.intersection(actor['goals']));owned.update(actor['goals'])
                a=actor['goals'][0];seen={a};todo=[a]
                while todo:
                    for v in graph[todo.pop()]-seen:seen.add(v);todo.append(v)
                self.assertTrue(set(actor['goals'])<=seen)
                self.assertIn(actor['appearance'],{'player','street','woman','hoodie','local'})
                # The optional authorial/local wardrobe role is metadata, not
                # a claim that the five shipping rigs have extra protected art.
                self.assertIn(actor['uniform'],{'captain','commander','pilot','navigation','engineer','maintenance','cargo','mechanic','medic','lab','research','service','cook','steward','security','miner'})
                self.assertTrue(actor.get('task'));tasks.add(actor['task'])
                self.assertTrue(localized.get('driftline.duty.'+actor['task']))

                if 'hurryGoal' in actor:self.assertIn(actor['hurryGoal'],actor['goals'])
        self.assertEqual({'driftline.duty.'+t for t in tasks},{k for k in localized if k.startswith('driftline.duty.')})
        self.assertTrue({'medical','security','cargo','tech','mess','bridge','mechanic','broker'}<=roles)
        self.assertTrue({'cook','steward','janitor','lab','miner','research','dock','clerk','passenger'}<=roles)
        self.assertEqual({sid:len(r['crew']) for sid,r in doc['interiors'].items()},
                         {'drift':16,'sluice':11,'cinder':11,'helix':13,'freeport':13,'ship':3})

    def test_source_has_floor_collision_and_real_dwell(self):
        src=(GAME/'cgame/DCrewDuty.m').read_text();world=(GAME/'cgame/DWorld.m').read_text()
        for x in ['DGround','DHull','WorldTraceMovement','pathFrom','dutyVisits','working','gapAt','yielding']:self.assertIn(x,src)
        self.assertIn('@"crew-shifts"',world);self.assertIn('[_crewDuty step:dt player:_player]',world)
if __name__=='__main__':unittest.main()
