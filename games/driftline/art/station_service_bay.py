"""Airlock services for Drift Station, in metres with +Z into the passage."""
from math import pi
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[3] / 'tools/art'))
from service_bay import lower_bank


class PipeRack:
    """Centre the floor fixture on its clip and translate the shared finishes."""
    paint = {'iron':'PropIron', 'rubber':'PropRubber', 'steel':'PropSteel',
             'oxide':'PropRed', 'silver':'PropSilver'}

    def __init__(self, mesh):
        self.mesh = mesh

    @staticmethod
    def point(p):
        return p[0], p[1], p[2] - .24

    def box(self, name, material, center, size, bevel=0):
        self.mesh.box(self.paint[material], self.point(center), size, bevel)

    def tube(self, name, material, start, end, radius, sides):
        self.mesh.tube(self.paint[material], self.point(start), self.point(end), radius, sides)


def sill(m):
    lower_bank(PipeRack(m))


def louvres(m):
    """Cool recessed inspection lamp, service cabinet and overhead returns."""
    m.box('PropIron', (0, 1.36, .034), (3, 2.72, .068), .025)
    for x in (-1.35, 1.35):
        m.box('PropSteel', (x, .93, .12), (.21, 1.86, .175), .035)
        m.box('PropRubber', (x, .91, .21), (.13, 1.54, .032))
        for dx in (-.039, .039):
            m.tube('PropSilver', (x+dx,.11,.235), (x+dx,1.74,.235), .024, 6)
        m.box('PropIron', (x, 1.01, .247), (.20, .39, .097))
        m.box('PropOchre', (x, .91, .30), (.125, .025, .014))
    m.box('PropSteel', (-.59,.92,.109), (1.10,1.52,.105))
    m.box('PropRubber', (-.59,.92,.162), (.99,1.39,.036))
    m.box('Light', (-.59,.92,.19), (.72,1.24,.037))
    for j in range(12):
        m.box('PropIron', (-.59,.31+j*.111,.244), (.974,.066,.094))
    for x in (-.88,-.30):
        m.box('PropSteel', (x,.92,.295), (.04,1.4,.026))
    m.box('PropIron', (.62,.93,.133), (.99,1.57,.156), .045)
    m.box('PropSteel', (.62,.96,.223), (.81,1.29,.061), .019)
    m.panel('PropDetail', (.62,1.13,.256), .63,.62, detail='VENT')
    m.box('PropRed', (.62,.53,.26), (.80,.096,.02))
    for i, mat in enumerate(('PropSteel','PropIron','PropRed','PropSteel')):
        y, z = 1.93+i*.21, .165+.022*i
        m.tube(mat, (-1.5,y,z), (1.5,y,z), .094, 10)
        for side in (-1,1):
            m.tube('PropSilver', (side*1.14,y,z), (side*1.19,y,z), .111, 8)
            m.tube('PropIron', (side*1.19,y,z), (side*1.36,y,z), .119, 8)
    for x in (-1.29,1.29):
        m.tube('PropSteel', (x,1.76,.247), (x,2.68,.321), .045, 8)


def mount_services(w):
    # Four unbroken wall spans between the corner posts and lateral doors.
    for side in (-1, 1):
        for z in (50.60, 57.40):
            yaw = -side*pi/2
            w.place('ServiceSill', (side*3.555,0,z), yaw=yaw, clip=(.24,.9,1.5))
            w.place('ServiceLouvres', (side*3.795,.93,z), yaw=yaw)
            w.props[-1]['mount'] = 'airlock-side-wall'
            # Rake across the collars from the opening in the slats.
            w.spot((side*3.36,1.86,z-side*.59), (side*3.49,.38,z+.34*side),
                   cone=77, strength=460, color=(.52,.75,1.0))
