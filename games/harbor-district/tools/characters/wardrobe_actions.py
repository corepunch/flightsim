"""Wardrobe joint math and the existing scripted punch gesture."""
from math import cos, sin
import numpy as np


def rx(a):
    c,s = cos(a),sin(a)
    return np.array([[1,0,0],[0,c,-s],[0,s,c]])


def ry(a):
    c,s = cos(a),sin(a)
    return np.array([[c,0,s],[0,1,0],[-s,0,c]])


def rz(a):
    c,s = cos(a),sin(a)
    return np.array([[c,-s,0],[s,c,0],[0,0,1]])


def unit(v):
    return v/np.linalg.norm(v)


def aim(a,b):
    a,b = unit(a),unit(b)
    x,y,z = np.cross(a,b)
    skew = np.array([[0,-z,y],[z,0,-x],[-y,x,0]])
    return np.eye(3)+skew+skew@skew/(1+a@b)


def leg(points, side, shift, ankle, pitch, joints):
    """Solve the knee in the forward bend plane with a level planted sole."""
    hip,knee,foot = [points[side+name] for name in ('Thigh','Calf','Foot')]
    a,b = np.linalg.norm(knee-hip),np.linalg.norm(foot-knee)
    target = ankle-hip-shift
    d = min(np.linalg.norm(target),a+b-1e-6)
    axis = unit(target)
    forward = np.array([0.,0.,1.])
    pole = unit(forward-axis*(forward@axis))
    reach = (a*a-b*b+d*d)/(2*d)
    upper = reach*axis + pole*np.sqrt(a*a-reach*reach)
    thigh = aim(knee-hip,upper)
    calf = aim(foot-knee,d*axis-upper)
    joints[side+'Thigh'] = thigh
    joints[side+'Calf'] = thigh.T@calf
    joints[side+'Foot'] = calf.T@rx(pitch)


def punch_clip(rig):
    rotations = []
    shift = np.array([0.,-.012,0.])
    for frame in range(13):
        t = min(frame/4,(12-frame)/8)
        reach = t*t*(3-2*t)
        twist,lean = .47*reach,.035+.18*reach
        joints = {'Spine_1':ry(twist)@rx(lean),'Head':ry(-twist)@rx(-.7*lean)}
        for side,sign in [('L_',1),('R_',-1)]:
            leg(rig.points,side,shift,rig.points[side+'Foot'],0.,joints)
            swing = -.04-(1.51 if sign==-1 else .18)*reach
            elbow = -.15+(.03 if sign==-1 else -1.32)*reach
            joints[side+'UpperArm'] = rx(swing)@rz(-sign*.20)
            joints[side+'ForeArm'] = rx(elbow)
            joints[side+'Finger'] = joints[side+'Finger01'] = rz(-sign*(.14+.9*reach))
        rotations.append([joints.get(name,np.eye(3)) for name in rig.names])
    return rig.clip(np.array(rotations),np.tile(shift,(len(rotations),1)))
