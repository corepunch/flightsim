"""Small deterministic tests of full campaign extraction and its report."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"tools"))
import campaign_playtest as play


def mission(width, destinations, door_edges=()):
    exit_cell = [width-1, 0, 0]
    return dict(location="Fixture <east>", tactics=dict(
        width=width, height=1, levels=1, origin=[3, -9], tiles="."*(width-1)+"E",
        units=[[0, 0, 0, 0]], corporal=0, exit=exit_cell,
        destinations=[*destinations, exit_cell], doorEdges=list(door_edges), edges=[0]*width))


class CampaignPlaytest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.work.cleanup)
        cls.binary = Path(cls.work.name)/"play"
        play.compile_bot(cls.binary)

    def test_extracts_after_waypoint_and_opens_door(self):
        board = mission(9, [[2, 0, 0]], [[4, 0, 5, 0]])
        result = play.assess(self.binary, board, "01", 6, 42, 4)
        self.assertEqual(result, play.assess(self.binary, board, "01", 6, 42, 4))
        self.assertEqual(result["stats"]["checkpoints"], [6, 6])
        self.assertEqual(result["stats"]["opened"], 6)
        self.assertEqual(result["heat"]["visits"], [6]*9)
        self.assertEqual([stats["success"] for stats in result["styles"].values()], [2, 2, 2])
        self.assertFalse(result["failures"])
        short = play.assess(self.binary, board, "01", 3, 42, 1)
        self.assertEqual(short["stats"]["checkpoints"], [3, 0])
        self.assertEqual(short["stats"]["timeout"], 3)
        self.assertEqual(len(short["failures"]), 3)

    def test_without_door_and_with_only_extraction(self):
        board = mission(5, [])
        result = play.assess(self.binary, board, "02", 3, 42, 1)
        self.assertEqual(result["stats"]["success"], 3)
        self.assertEqual(result["stats"]["opened"], 0)
        self.assertEqual(result["stats"]["turns"], 1)
        with tempfile.TemporaryDirectory() as work:
            out = Path(work)
            play.publish(out, [result])
            self.assertEqual(json.loads((out/"report.json").read_text()), [result])
            html = (out/"report.html").read_text()
            self.assertIn("Fixture &lt;east&gt;", html)
            self.assertEqual(html.count("<svg "), 5)

    def test_route_trials_use_crossings_and_leave_free_play_unchanged(self):
        grid = dict(width=5, height=5, levels=1, origin=[0,0],
                    tiles="..E.."+"....."+"..#.."+"....."+".....",
                    units=[[2,4,0,0]], corporal=0, exit=[2,0,0], destinations=[[2,0,0]],
                    edges=[0]*25, doorEdges=[])
        board = dict(location="Fork", tactics=grid)
        sections = [[2, ["West",0,1], ["East",3,4]]]
        args = self.binary, board, "02", 12, 73, 4
        free = play.assess(*args)
        result = play.assess(*args, sections)
        self.assertEqual(result["heat"], free["heat"])
        self.assertEqual(result["stats"], free["stats"])
        crossing, = result["crossings"]
        self.assertEqual(crossing["reached"], 12)
        self.assertEqual(crossing["split"], 0)
        self.assertEqual(sum(p["free"] for p in crossing["lanes"]), 12)
        self.assertEqual([p["forced"]["success"] for p in crossing["lanes"]], [12,12])
        self.assertIn("Forced wins", play.route_table(result))
        with self.assertRaisesRegex(ValueError, "Unclassified"):
            play.assess(*args, [[2, ["West",0,1]]])

    def test_crossfire_needs_one_target_in_one_turn_and_distinct_angles(self):
        # Centre of a 5x5 board. West, north and east form one exposure.
        lines = [(1,12,11), (1,12,7), (1,12,13), (2,12,11), (2,12,13)]
        self.assertEqual(list(play.crossfire_cells(lines, 5)), [12,12])
        # Acute angles, different targets and separate turns cannot combine.
        lines = [(1,12,11), (1,12,6), (1,8,9), (2,12,13)]
        self.assertEqual(list(play.crossfire_cells(lines, 5)), [])

    def test_curve_uses_free_rates_and_flags_only_rises(self):
        def board(number, wins, runs):
            stats = dict(success=wins, runs=runs)
            return dict(number=number, label="A & B", stats=stats,
                        styles={name: stats for name in play.STYLES})
        first = board("01", 3, 4)
        self.assertEqual(play.difficulty_curve([first]), "")
        table = play.difficulty_curve([first, board("02", 4, 8), board("03", 3, 5)])
        self.assertIn("A &amp; B", table)
        self.assertIn("-25.0 pp", table)
        self.assertIn('<strong class="rise">+10.0 pp</strong>', table)
        self.assertEqual(table.count('class="rise"'), 1)

    def test_comparison_requires_matching_trials(self):
        board = play.assess(self.binary, mission(5, []), "01", 3, 42, 4)
        self.assertIn("Fixture &lt;east&gt;", play.compare([board], [board]))
        with self.assertRaisesRegex(ValueError, "matching seed"):
            play.compare([board], [dict(board, seed=43)])
