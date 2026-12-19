"""Compile one authored Harbor District map."""
import argparse
from pathlib import Path
from city.district import cook

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('plan',type=Path)
    parser.add_argument('output',type=Path)
    args = parser.parse_args()
    cook(args.plan,args.output)
