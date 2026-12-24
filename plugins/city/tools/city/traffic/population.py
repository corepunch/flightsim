"""Keep authored mission identities attached to geography across city recooks."""
import numpy as np


def reserve_slots(rows,anchors,match,*,label):
    """Place unique geographic matches into stable legacy population slots.

    Other procedural slots keep their relative order. Fail explicitly if a
    campaign location is no longer available instead of silently assigning a
    different actor or car. This preserves current mission references while
    leaving the rest of the population generated.
    """
    result=[None]*len(rows)
    used=set()
    for key,anchor in sorted(anchors.items(),key=lambda item:int(item[0])):
        slot=int(key)
        if not 0<=slot<len(rows):
            raise ValueError(f'{label} slot {slot} is outside the population')
        matches=[(score,i,value) for i,row in enumerate(rows) if i not in used
                 for score,value in [match(row,anchor)] if score is not None]
        if not matches:
            raise ValueError(f'No clear {label} for authored slot {slot}: {anchor}')
        _,i,value=min(matches,key=lambda item:(item[0],item[1]))
        result[slot]=value; used.add(i)
    remaining=iter(row for i,row in enumerate(rows) if i not in used)
    return [next(remaining) if row is None else row for row in result]


def patrol_slots(rows,anchors):
    def match(row,anchor):
        if len(row)<4: return None,row
        a,b=np.asarray(anchor,dtype=float)
        points=np.asarray(row,dtype=float)
        x,y=points[0],points[len(row)//2]
        forward=np.linalg.norm(a-x)+np.linalg.norm(b-y)
        backward=np.linalg.norm(a-y)+np.linalg.norm(b-x)
        if min(forward,backward)>4:
            return None,row
        # Rotating the loop puts its first point on the authored end without
        # introducing a duplicate segment or a discontinuity.
        if backward<forward:
            i=len(row)//2
            return float(backward),row[i:]+row[:i]
        return float(forward),row
    return reserve_slots(rows,anchors,match,label='patrol')


def _parking_match(row,anchor):
    pose,model,_,_=row
    distance=float(np.linalg.norm(np.asarray(pose[:2])-anchor['position']))
    return (distance if model==anchor['model'] and distance<=2 else None),row


def parking_required(rows,anchors):
    """Reserve campaign cars before random occupancy chooses its sample."""
    used=set()
    for key,anchor in anchors.items():
        matches=[(score,i) for i,row in enumerate(rows) if i not in used
                 for score,_ in [_parking_match(row,anchor)] if score is not None]
        if not matches:
            raise ValueError(f'No clear parked car for authored slot {key}: {anchor}')
        used.add(min(matches)[1])
    return used


def parking_slots(rows,anchors):
    if not anchors:
        return rows
    result=[rows[0],*reserve_slots(rows[1:],{str(int(k)-1):v for k,v in anchors.items()},_parking_match,label='parked car')]
    return result
