"""Fold a single side photograph over both shoes, including the sole strip."""
import numpy as np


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
    grid=np.arange(len(profile)*5).reshape(-1,5)
    rim=np.concatenate((grid[0,:-1],grid[:-1,-1],grid[-1,:0:-1],grid[:0:-1,0]))
    top=[]
    for row in grid[:-1]:
        for a in row[:-1]:
            top.extend(((a,a+5,a+6),(a,a+6,a+1)))

    for prefix,side in (("Left",1),("Right",-1)):
        foot=joints[prefix+"Foot"]
        toe=joints[prefix+"ToeBase"]
        length=(joints[prefix+"Toe_End"][2]-foot[2])/.20
        points,uv,skin=[],[],[]
        for z,radius,edge,crown,v in profile:
            forward=foot[2]+z*length
            flex=np.clip(.5+(forward-toe[2])/(.11*scale),0.,1.)
            flex=flex*flex*(3-2*flex)
            if trainer:
                edge=min(edge,.085)
                crown=min(crown,.126)
            for lateral in (-1,-.5,0,.5,1):
                x=foot[0]+scale*width*(radius*lateral-side*.006*max(0,(z-.12)/.095))
                y=edge+(crown-edge)*(1-lateral**2)
                points.append((x,y*scale,forward))
                # Both sides meet at the tongue. Each half-lace ends on
                # that centerline, then the leather runs down to the welt.
                # Turn the toe and heel into the plain leather on the side
                # so the centerline fold stops before the vertical end caps.
                turn=max(0.,(.16-v)/.125,(v-.85)/.13)
                u=.34*abs(lateral)+turn*.29*(1-abs(lateral))
                uv.append((u,v))
                skin.append({prefix+"Foot":1-flex,prefix+"ToeBase":flex})

        faces=top.copy()
        previous=rim
        for height,u in ((.022 if trainer else .018,.875),(0.,.975)):
            ring=np.arange(len(points),len(points)+len(rim))
            for i in rim:
                x,_,z=points[i]
                row,col=divmod(i,5)
                points.append((x,height*scale,z))
                # Curl the two ends of the side picture around the shoe.
                v=profile[row][4]
                if row==0 or row==len(profile)-1:
                    v+=np.sign(v-.5)*.009*min(col,4-col)
                uv.append((u,v))
                skin.append(skin[i])
            for i in range(len(rim)):
                a,b=previous[i-1],previous[i]
                c,d=ring[i],ring[i-1]
                faces.extend(((a,b,c),(a,c,d)))
            previous=ring

        # Share the entire outer edge, including its UVs and toe weights.
        # The underside samples only the thin rubber strip on the right.
        bottom=np.empty_like(grid)
        bottom.flat[rim]=previous
        for i in grid[1:-1,1:-1].flat:
            x,_,z=points[i]
            bottom.flat[i]=len(points)
            points.append((x,0.,z))
            uv.append((1.,uv[i][1]))
            skin.append(skin[i])
        faces.extend((bottom.flat[a],bottom.flat[c],bottom.flat[b]) for a,b,c in top)
        emit("shoe",points,faces,uv,skin)
