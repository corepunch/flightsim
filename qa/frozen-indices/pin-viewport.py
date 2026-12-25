from pathlib import Path
p=Path('sources/app/main.m')
s=p.read_text();k='NSRect frame = NSMakeRect(0, 0, 1600, 900);'
assert s.count(k)==1;s=s.replace(k,'NSRect frame = getenv("HARBOR_HOST_OUTPUT") ? NSMakeRect(0, 0, 960, 540) : NSMakeRect(0, 0, 1600, 900);')
p.write_text(s)
