"""Wrap a shared half-upper over the tongue, toe box and sides of each shoe."""
import numpy as np


# One half of the trainer, heel to toe. The centre of the tongue stays
# on U=0. Each row then turns over the shoulder and ends at the welt.
# The shorter end rows curl the toe and heel seams across the end caps.
#             shoulder U, welt U, welt V
TRAINER_WRAP = (
    (.26, .40, 1.00), (.39, .82, .91), (.41, .83, .72), (.42, .83, .565),
    (.45, .83, .405), (.53, .83, .22), (.49, .81, .10), (.25, .41, 0.),
)


def shoes(appearance, joints, scale, emit):
    width = {"player":1.13, "street":1.16, "woman":.98, "local":1.18}[appearance]
    trainer = appearance == "street"
    # Ankle-relative length, half width, edge height, crown and side picture V.
    # The toe is at the top of the photograph and the heel at the bottom.
    profile = [
        (-.061,.026,.087,.110,.98), (-.043,.044,.104,.144,.92),
        (.001,.047,.118,.165,.81), (.038,.047,.096,.140,.68),
        (.065,.049,.074,.112,.51), (.090,.051,.056,.087,.36),
        (.118,.054,.047,.066,.235), (.153,.056,.042,.058,.15),
        (.187,.048,.040,.055,.092), (.207,.023,.036,.046,.035)]
    player = appearance == "player"
    if player:
        # Broad forefoot and a tapered heel, with room for the trouser cuff.
        profile = [
            (-.080,.034,.071,.091,.946), (-.056,.050,.096,.134,.865),
            (.002,.053,.112,.157,.70), (.052,.055,.085,.122,.56),
            (.110,.062,.066,.094,.405), (.174,.069,.062,.083,.235),
            (.224,.063,.061,.077,.127), (.250,.035,.057,.068,.055)]
    columns=3 if player else 5
    grid=np.arange(len(profile)*columns).reshape(-1,columns)
    # Raise the full thickness of the outsole at the toe.
    sole_lift = [max(0.,(z-.174)/.076)*.005*scale if player else 0.
                 for z,_,_,_,_ in profile]
    rim=np.concatenate((grid[0,:-1],grid[:-1,-1],grid[-1,:0:-1],grid[:0:-1,0]))
    top=[]
    for row in grid[:-1]:
        for a in row[:-1]:
            top.extend(((a,a+columns,a+columns+1),(a,a+columns+1,a+1)))

    for prefix,side in (("Left",1),("Right",-1)):
        foot=joints[prefix+"Foot"]
        toe=joints[prefix+"ToeBase"]
        length=(joints[prefix+"Toe_End"][2]-foot[2])/.20
        points,uv,skin=[],[],[]
        for row,(z,radius,edge,crown,v) in enumerate(profile):
            forward=foot[2]+z*length
            flex=np.clip(.5+(forward-toe[2])/(.11*scale),0.,1.)
            flex=flex*flex*(3-2*flex)
            if trainer:
                edge=min(edge,.085)
                crown=min(crown,.126)
            for lateral in np.linspace(-1,1,columns):
                x=foot[0]+scale*width*(radius*lateral-side*.006*max(0,(z-.12)/(.130 if player else .095)))
                y=edge+(crown-edge)*(1-lateral**2)
                points.append((x,y*scale,forward))
                if player:
                    u=TRAINER_WRAP[row][0]*abs(lateral)
                else:
                    # Pedestrian profiles turn into plain leather at the caps.
                    turn=max(0.,(.16-v)/.125,(v-.85)/.13)
                    u=.34*abs(lateral)+turn*.29*(1-abs(lateral))
                uv.append((u,v))
                skin.append({prefix+"Foot":1-flex,prefix+"ToeBase":flex})

        faces=top.copy()
        previous=rim
        welt = .034 if player else .022 if trainer else .018
        seams=[]
        for height,strip in ((welt,.875),(0.,.975)):
            ring=np.arange(len(points),len(points)+len(rim))
            for i in rim:
                x,_,z=points[i]
                row,col=divmod(i,columns)
                points.append((x,height*scale+sole_lift[row],z))
                u,v=strip,profile[row][4]
                if player and height==welt:
                    _,u,v=TRAINER_WRAP[row]
                    if col==1:  # centre of the toe or heel cap
                        u=0.
                elif player:
                    # Follow the centre of the tread all the way to both caps.
                    if col==1:
                        u=1.
                        v+=.009 if row==0 else -.009
                elif row==0 or row==len(profile)-1:
                    v+=np.sign(v-.5)*.009*min(col,columns-1-col)
                uv.append((u,v))
                skin.append(skin[i])
            for i in range(len(rim)):
                a,b=previous[i-1],previous[i]
                c,d=ring[i],ring[i-1]
                faces.extend(((a,b,c),(a,c,d)))
            previous=ring
            if player and height==welt:
                # The upper ends on a curved boundary. Unroll the rubber
                # around the same edge in its own straight vertical strip.
                previous=np.arange(len(points),len(points)+len(rim))
                for i,src,dst in zip(rim,ring,previous,strict=True):
                    row,col=divmod(i,columns)
                    v=profile[row][4]+(.009 if row==0 else -.009)*(col==1)
                    points.append(points[src])
                    uv.append((.862,v))
                    skin.append(skin[src])
                    seams.append((src,dst))

        # Share the entire outer edge, including its UVs and toe weights.
        # The underside samples only the thin rubber strip on the right.
        bottom=np.empty_like(grid)
        bottom.flat[rim]=previous
        for i in grid[1:-1,1:-1].flat:
            x,_,z=points[i]
            bottom.flat[i]=len(points)
            points.append((x,sole_lift[i//columns],z))
            uv.append((1.,uv[i][1]))
            skin.append(skin[i])
        faces.extend((bottom.flat[a],bottom.flat[c],bottom.flat[b]) for a,b,c in top)
        emit("shoe",points,faces,uv,skin,seams)
