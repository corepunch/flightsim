"""Local feature indexes shared by street and building geometry."""
import re

import shapely as geo
import numpy as np

LOW = np.array([-500,-500])
FRAME = geo.box(*LOW,*-LOW)

STOREY_HEIGHT = 3.45
BRIDGE_CLEARANCE = 3.8
UNPAVED = {'gravel','ground','fine_gravel','dirt','earth','sand','unpaved','compacted','pebblestone'}


def number(value, default=0):
    match = re.match(r'^\s*(\d+(?:[.,]\d+)?)', str(value))
    return float(match[1].replace(',','.')) if match else default


class Survey:
    def __init__(self):
        self.ways, self.controls, self.kerbs = [], [], []
        self.paths = []
        self.obstacles, self.shelters = [], []
        self.cover, self.landuse, self.uses = [], [], []
        self.main_doors, self.door_tags = set(), []
        self.doors = geo.STRtree([])
        self.set_buildings([])

    def set_buildings(self,objects):
        self.footprints = geo.STRtree([p for p,t in objects])
        self.tags = [t for p,t in objects]

    @staticmethod
    def open_roof(tags):
        return tags.get('building:part',tags.get('building')) in ('roof','carport','shelter')

    @staticmethod
    def garage(tags):
        return (tags.get('parking')=='multi-storey' or tags.get('building')=='parking'
                or tags.get('building:part')=='parking')

    def building(self,polygon,*,exclude_garages=False):
        ids = self.footprints.query(polygon.representative_point(),predicate='within')
        if not len(ids):
            return {}
        # Combine parent use and construction date with more specific part tags.
        tags = {}
        for i in sorted(ids,key=lambda i:-self.footprints.geometries[i].area):
            if exclude_garages and self.garage(self.tags[i]):
                continue
            tags.update(self.tags[i])
        return tags
