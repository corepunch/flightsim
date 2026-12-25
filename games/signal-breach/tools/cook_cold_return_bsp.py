"""Cook the authored Cold Return deck, not the retired Relay level."""
from cold_return import load
from tactical_bsp_cook import (build,ase,box_polys,round_polys,screen_poly,q3,role_key,cook_level)

def main():
    cook_level(load(),basename='cold-return',prefix='cold')

if __name__=='__main__':main()
