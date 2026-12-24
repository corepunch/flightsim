"""QA-only physical receiver geometry check on the shipping IBSP, not brushes."""
from check_compiled_stations import Bsp, MAP
B=Bsp(MAP/'freeport.bsp')
def top(x,z):return 1.10-.50*B.sweep((x,1.10,z),(x,.60,z),(.035,.02,.035))-.02
assert abs(top(5.8,28.28)-.76)<.02 and abs(top(5.39,28.28)-.99)<.02
h=(.21,.075,.16)
assert B.sweep((.88,1.18,34.52),(.88,1.18,35.25),h)==1
for y in (.8,1.48):assert B.sweep((.88,y,34.52),(.88,y,35.25),h)<1
assert B.sweep((4.,.85,29.57),(7.85,.85,29.57),(.32,.8,.32))<1
print('PASS actual sink is recessed 23cm below lip; tray return opening physically clear, solid above/below, chiller collision real')
