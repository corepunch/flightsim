"""Offline retargeting on caller-supplied rigid pose matrices in world metres.

This module contains no particular game's skeleton, animation or art. A source
adapter supplies actual motion, semantic joint mappings and physical contact
constraints. It retains target rest translations and does not change ordinary
locomotion, skin weights or simulation root tracks. Contact solving is explicit:
callers decide which points to constrain and must audit measured residuals.
"""
from dataclasses import dataclass
import heapq
import numpy as np


def normalize(vector):
    vector = np.asarray(vector, dtype=float)
    length = np.linalg.norm(vector)
    if not np.isfinite(length) or length < 1e-10:
        raise ValueError("Invalid zero direction")
    return vector / length


def rotation_between(start, end):
    """Proper shortest-arc rotation, including the antiparallel case."""
    a, b = normalize(start), normalize(end)
    c = float(np.clip(np.dot(a, b), -1, 1))
    if c < -1 + 1e-9:
        axis = normalize(np.cross(a, np.eye(3)[np.argmin(abs(a))]))
        return 2 * np.outer(axis, axis) - np.eye(3)
    x, y, z = np.cross(a, b)
    K = np.array([[0, -z, y], [z, 0, -x], [-y, x, 0]])
    return np.eye(3) + K + K @ K / (1 + c)


def rigid(matrices, tolerance=1e-5):
    matrices = np.asarray(matrices, dtype=float)
    if matrices.ndim < 2 or matrices.shape[-2:] != (4, 4) or matrices.size == 0 or not np.isfinite(matrices).all():
        raise ValueError("Expected finite affine matrices")
    if np.max(abs(matrices[...,3,:] - [0, 0, 0, 1])) > tolerance:
        raise ValueError("Non-affine matrix")
    R = matrices[..., :3, :3]
    if np.max(abs(np.swapaxes(R,-2,-1) @ R - np.eye(3))) > tolerance or np.max(abs(np.linalg.det(R)-1)) > tolerance:
        raise ValueError("Expected proper rigid rotations")
    return matrices


@dataclass(frozen=True)
class Rig:
    names: tuple
    parents: tuple
    bind: np.ndarray

    def __post_init__(self):
        B = rigid(self.bind).copy()
        N = len(self.names)
        if N == 0 or B.shape != (N,4,4) or len(self.parents) != N or len(set(self.names)) != N:
            raise ValueError("Inconsistent skeleton")
        if any(not isinstance(p, (int, np.integer)) or p < -1 or p >= j for j,p in enumerate(self.parents)):
            raise ValueError("Parents must precede their children")
        local = B.copy()
        for j,p in enumerate(self.parents):
            if p >= 0:
                local[j] = np.linalg.inv(B[p]) @ B[j]
        B.setflags(write=False)
        local.setflags(write=False)
        object.__setattr__(self, 'bind', B)
        object.__setattr__(self, 'local', local)
        object.__setattr__(self, 'index', {name:j for j,name in enumerate(self.names)})

    def world(self, local):
        local = rigid(local)
        if local.shape != self.bind.shape:
            raise ValueError("Pose and bind sizes differ")
        result = np.empty_like(local)
        for j,p in enumerate(self.parents):
            result[j] = local[j] if p < 0 else result[p] @ local[j]
        return result

    def local_pose(self, world):
        world = rigid(world)
        if world.shape != self.bind.shape:
            raise ValueError("Pose and bind sizes differ")
        output = world.copy()
        for j,p in enumerate(self.parents):
            if p >= 0:
                output[j] = np.linalg.inv(world[p]) @ world[j]
        return output

    def fk(self, rotations, root_positions=None):
        rotations = np.asarray(rotations,dtype=float)
        if rotations.shape != (len(self.names),3,3):
            raise ValueError("Invalid world rotation array")
        output = self.bind.copy()
        output[:,:3,:3] = rotations
        roots = root_positions if root_positions is not None else self.bind[:,:3,3]
        for j,p in enumerate(self.parents):
            output[j,:3,3] = roots[j] if p < 0 else output[p,:3,3] + rotations[p] @ self.local[j,:3,3]
        return rigid(output)

    def shift_to(self, pose, joint, position):
        output = rigid(pose).copy()
        target = self.index[joint]
        output[:,:3,3] += np.asarray(position,float) - output[target,:3,3]
        return output


def anatomical_frame(axis, forward=(0,0,1)):
    """Longitudinal axis + stable projected transverse reference (right-handed)."""
    a = normalize(axis)
    v = np.asarray(forward, float)
    v = v - a*np.dot(a,v)
    if np.linalg.norm(v) < 1e-6:
        v = np.eye(3)[np.argmin(abs(a))]
        v -= a*np.dot(a,v)
    b = normalize(v)
    return np.column_stack((a,b,np.cross(a,b)))


class Retarget:
    """Map target names to source names and optional homologous bone endpoints.

    Endpoint mappings align each target rest longitudinal axis to the source
    rest axis before applying actual source world rotations. Unmapped joints
    retain their target rest local rotation and follow their parent. Source
    rotations are never treated as if the two rigs had identical local axes.
    """
    def __init__(self, source, target, mapping, endpoints=None):
        self.source, self.target = source, target
        endpoints = endpoints or {}
        self.entries = {}
        for name, old in mapping.items():
            ti,si = target.index[name],source.index[old]
            A = np.eye(3)
            if name in endpoints:
                tchild,schild = endpoints[name]
                ta = target.bind[target.index[tchild],:3,3] - target.bind[ti,:3,3]
                sa = source.bind[source.index[schild],:3,3] - source.bind[si,:3,3]
                A = anatomical_frame(sa) @ anatomical_frame(ta).T
            self.entries[ti] = (si, source.bind[si,:3,:3].T @ A @ target.bind[ti,:3,:3])

    def pose(self, world):
        world = rigid(world)
        if world.shape != self.source.bind.shape:
            raise ValueError("Source motion does not match source skeleton")
        R = self.target.bind[:,:3,:3].copy()
        for j,p in enumerate(self.target.parents):
            if j in self.entries:
                si,A = self.entries[j]
                R[j] = world[si,:3,:3] @ A
            elif p >= 0:
                R[j] = R[p] @ self.target.local[j,:3,:3]
        return self.target.fk(R)


def solve_chain(rig, pose, names, endpoint, *, pole=None, end_rotation=None,
                minimum_margin=1e-5):
    """Two-segment analytic IK; preserve actual target lengths and end twist.

    The source-adapted elbow/knee supplies the bend plane by default. A caller
    may specify another measured contact-compatible bend direction. Targets
    beyond reach are reported, not silently described as reached. Other bones
    retain their prior local rotations, including all end-joint descendants.
    Returns `(new_pose, residual_metres)`.
    """
    a,b,c = (rig.index[name] for name in names)
    if rig.parents[b] != a or rig.parents[c] != b:
        raise ValueError("Contact chain must be consecutive")
    pose = rigid(pose)
    endpoint = np.asarray(endpoint,float)
    if endpoint.shape != (3,) or not np.isfinite(endpoint).all() or minimum_margin <= 0:
        raise ValueError("Invalid contact endpoint/margin")
    Pa,Pb,Pc = pose[[a,b,c], :3,3]
    d0 = np.linalg.norm(endpoint-Pa)
    direction = normalize(endpoint-Pa if d0>1e-10 else Pc-Pa)
    L1,L2 = np.linalg.norm(rig.local[b,:3,3]),np.linalg.norm(rig.local[c,:3,3])
    low,high = abs(L1-L2)+minimum_margin,L1+L2-minimum_margin
    if low>=high:
        raise ValueError("Invalid limb length")
    d = float(np.clip(d0,low,high))
    bend = np.asarray(pole,float) if pole is not None else Pb-Pa
    bend = bend-direction*np.dot(bend,direction)
    if np.linalg.norm(bend)<1e-8:
        bend = np.eye(3)[np.argmin(abs(direction))]
        bend -= direction*np.dot(bend,direction)
    along = (L1*L1-L2*L2+d*d)/(2*d)
    new_b = Pa+along*direction+np.sqrt(max(0,L1*L1-along*along))*normalize(bend)
    new_c = Pa+direction*d
    old_local = rig.local_pose(pose)
    R = pose[:,:3,:3].copy()
    R[a] = rotation_between(Pb-Pa,new_b-Pa) @ R[a]
    # First carry the old forearm with the changed upper segment, then aim it.
    carry = R[a] @ pose[a,:3,:3].T
    R[b] = rotation_between(carry@(Pc-Pb),new_c-new_b) @ carry @ R[b]
    R[c] = pose[c,:3,:3] if end_rotation is None else np.asarray(end_rotation,float)
    for j,p in enumerate(rig.parents):
        if j not in (a,b,c) and p >= 0:
            R[j] = R[p] @ old_local[j,:3,:3]
    output = rig.fk(R,pose[:,:3,3])
    return output,float(np.linalg.norm(output[c,:3,3]-endpoint))


def interpolate_rigid(a,b,fraction):
    """Shortest-arc quaternion interpolation of local rigid transforms."""
    a,b=rigid(a),rigid(b)
    if a.shape!=b.shape or not np.isfinite(fraction) or not 0<=fraction<=1:
        raise ValueError("Invalid interpolation")
    R=a[...,:3,:3];rel=np.swapaxes(R,-2,-1)@b[...,:3,:3]
    # Eigenvector axis handles rotations near pi without singular divisions.
    flat=rel.reshape(-1,3,3);out=[]
    for q in flat:
        angle=float(np.arccos(np.clip((np.trace(q)-1)/2,-1,1)))
        if angle<1e-8:
            out.append(np.eye(3));continue
        axis=np.array([q[2,1]-q[1,2],q[0,2]-q[2,0],q[1,0]-q[0,1]])
        if np.linalg.norm(axis)<1e-7:
            _,V=np.linalg.eigh((q+q.T)/2)
            axis=V[:,-1]
        axis=normalize(axis);x,y,z=axis
        K=np.array([[0,-z,y],[z,0,-x],[-y,x,0]])
        theta=angle*fraction
        out.append(np.eye(3)+np.sin(theta)*K+(1-np.cos(theta))*(K@K))
    result=a.copy()
    result[...,:3,:3]=R@np.asarray(out).reshape(rel.shape)
    result[...,:3,3]=(1-fraction)*a[...,:3,3]+fraction*b[...,:3,3]
    return rigid(result)


def blend_pose(rig,a,b,fraction):
    return rig.world(interpolate_rigid(rig.local_pose(a),rig.local_pose(b),fraction))


def transfer_relative_rotation(source, target, source_pose, target_pose, source_joint,
                               target_joint, source_direction, target_direction):
    """Transfer an actual parent's child rotation delta in anatomical rest axes.

    Useful for corresponding smaller chains (e.g. digits) where several
    target joints may correspond to one capture channel. The target's own
    rest positions, spread and joint axes are unchanged.
    """
    si,ti=source.index[source_joint],target.index[target_joint]
    sp,tp=source.parents[si],target.parents[ti]
    if sp < 0 or tp < 0:
        raise ValueError("Relative rotation needs parents")
    source_pose=rigid(source_pose)
    if source_pose.shape != source.bind.shape:
        raise ValueError('Source relative rotation needs the matching skeleton')
    source_local=source_pose[sp,:3,:3].T@source_pose[si,:3,:3]
    delta=source.bind[sp,:3,:3]@source_local@source.bind[si,:3,:3].T
    A=anatomical_frame(target_direction)@anatomical_frame(source_direction).T
    parent=target.bind[tp,:3,:3]
    local=target.local_pose(target_pose)
    local[ti,:3,:3]=parent.T@A@delta@A.T@parent@target.local[ti,:3,:3]
    return target.world(local)


def smooth_state_path(states, allowed, initial, terminal, maximum_step,
                      *, change_cost=5.0, forbidden_edges=None):
    """Minimum-deviation continuous path through measured feasible states.

    This is an offline authoring helper. `allowed[k,s]` is computed by the
    caller from physical feasibility at sample k, not from an actor ID.
    `forbidden_edges[k]` optionally contains `(previous, next)` state pairs
    which fail a measured swept/interpolated contact test between k-1 and k.
    The endpoints are fixed. Return the selected integer states or `None`
    for an impossible path; never silently enlarge the articulation bound.
    """
    states=np.asarray(states,dtype=float)
    allowed=np.asarray(allowed)
    if (states.ndim!=2 or not states.size or not np.isfinite(states).all() or
            allowed.ndim!=2 or allowed.shape[1]!=len(states) or not len(allowed) or
            allowed.dtype!=np.bool_ or not isinstance(initial,(int,np.integer)) or
            not isinstance(terminal,(int,np.integer)) or not 0<=initial<len(states) or
            not 0<=terminal<len(states) or not np.isfinite(maximum_step) or maximum_step<=0 or
            not np.isfinite(change_cost) or change_cost<0):
        raise ValueError('Invalid feasible-state trajectory input')
    if not allowed[0,initial] or not allowed[-1,terminal]:return None
    K=len(states);N=len(allowed);forbidden_edges=forbidden_edges or {}
    for k,edges in forbidden_edges.items():
        if not isinstance(k,(int,np.integer)) or not 1<=k<N:
            raise ValueError('Invalid transition sample')
        for a,b in edges:
            if not isinstance(a,(int,np.integer)) or not isinstance(b,(int,np.integer)) or not 0<=a<K or not 0<=b<K:
                raise ValueError('Invalid transition state')
    delta=states[:,None]-states[None,:]
    transition=np.sum(delta*delta,axis=2)*change_cost
    transition[np.max(abs(delta),axis=2)>maximum_step]=np.inf
    cost=np.sum(states*states,axis=1)
    previous=np.full(K,np.inf);previous[initial]=cost[initial];paths=[]
    for i in range(1,N):
        q=previous[:,None]+transition
        for a,b in forbidden_edges.get(i,()):q[a,b]=np.inf
        k=np.argmin(q,axis=0);current=q[k,np.arange(K)]+cost
        current[~allowed[i]]=np.inf
        if not np.isfinite(current).any():return None
        paths.append(k);previous=current
    if not np.isfinite(previous[terminal]):return None
    selected=np.zeros(N,dtype=np.int64);selected[-1]=terminal
    for i in range(N-1,0,-1):selected[i-1]=paths[i-1][selected[i]]
    return selected


def smooth_state_path_lazy(states, count, initial, terminal, maximum_step,
                           feasible, *, change_cost=5.0, forbidden_edges=None):
    """The same minimum-deviation path with on-demand physical feasibility.

    ``feasible(sample_index, state_index)`` must return a Boolean measured
    from the caller's geometry. It is called at most once per sample/state
    during this search. The graph, fixed endpoints, bounded articulation and
    swept-edge exclusions are identical to :func:`smooth_state_path`.
    Dijkstra visits only states potentially needed by a minimum-cost path,
    avoiding expensive surface tests for many irrelevant alternatives.
    Equal-cost paths may differ, but none bypass a feasibility check.
    """
    states = np.asarray(states, dtype=float)
    if (states.ndim != 2 or not states.size or not np.isfinite(states).all() or
            not isinstance(count, (int, np.integer)) or count < 1 or
            not isinstance(initial, (int, np.integer)) or not 0 <= initial < len(states) or
            not isinstance(terminal, (int, np.integer)) or not 0 <= terminal < len(states) or
            not np.isfinite(maximum_step) or maximum_step <= 0 or
            not np.isfinite(change_cost) or change_cost < 0 or not callable(feasible)):
        raise ValueError('Invalid feasible-state trajectory input')
    K, N = len(states), int(count)
    blocked = {}
    for sample, edges in (forbidden_edges or {}).items():
        if not isinstance(sample, (int, np.integer)) or not 1 <= sample < N:
            raise ValueError('Invalid transition sample')
        for a, b in edges:
            if (not isinstance(a, (int, np.integer)) or not isinstance(b, (int, np.integer)) or
                    not 0 <= a < K or not 0 <= b < K):
                raise ValueError('Invalid transition state')
            blocked.setdefault(sample, set()).add((a, b))

    delta = states[:, None] - states[None, :]
    transition = np.sum(delta * delta, axis=2) * change_cost
    neighbours = [np.flatnonzero(row) for row in np.max(abs(delta), axis=2) <= maximum_step]
    cost = np.sum(states * states, axis=1)
    known = {}

    def allowed(i, k):
        key = (i, int(k))
        if key not in known:
            value = feasible(*key)
            if not isinstance(value, (bool, np.bool_)):
                raise ValueError('Physical feasibility must return a Boolean')
            known[key] = value
        return known[key]

    if not allowed(0, initial) or not allowed(N - 1, terminal):
        return None
    if N == 1:
        return np.array([initial], dtype=np.int64) if initial == terminal else None
    best = np.full((N, K), np.inf)
    parent = np.full((N, K), -1, dtype=np.int64)
    best[0, initial] = cost[initial]
    queue = [(cost[initial], 0, initial)]
    while queue:
        value, i, k = heapq.heappop(queue)
        if value != best[i, k]:
            continue
        if i == N - 1:
            selected = np.empty(N, dtype=np.int64)
            selected[-1] = terminal
            for j in range(N - 1, 0, -1):
                selected[j - 1] = parent[j, selected[j]]
            return selected
        for next_state in neighbours[k]:
            if (i + 1 == N - 1 and next_state != terminal) or (k, next_state) in blocked.get(i + 1, ()):
                continue
            # A bounded-step path cannot reach a terminal farther away than
            # the number of remaining transitions, irrespective of geometry.
            if np.max(abs(states[next_state] - states[terminal])) > maximum_step * (N - 2 - i) + 1e-12:
                continue
            candidate = value + transition[k, next_state] + cost[next_state]
            if candidate >= best[i + 1, next_state] or not allowed(i + 1, next_state):
                continue
            best[i + 1, next_state] = candidate
            parent[i + 1, next_state] = k
            heapq.heappush(queue, (candidate, i + 1, next_state))
    return None
