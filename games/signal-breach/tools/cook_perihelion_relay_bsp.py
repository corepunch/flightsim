"""Cook Perihelion Relay as its own authored, independent tactical world."""
from perihelion_relay import load
from tactical_bsp_cook import cook_level
from make_perihelion_signs import make_signs

def main():
    cook_level(load(),basename='perihelion-relay',prefix='perihelion',signs=make_signs)

if __name__=='__main__':main()
