"""Use Harbor itself as a deterministic fixture. No external assets required."""
from pathlib import Path
import sys
import tempfile

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/"tools/characters"))
from head_pca import closest, collect, fitted, register, safe_shape, train

tri = np.array([[[0.,0.,0.], [1.,0.,0.], [0.,1.,0.]]])
probe = np.array([[.2,.3,1.], [1.,1.,0.], [-1.,0.,0.]])
np.testing.assert_allclose(closest(probe,tri), [[.2,.3,0.], [.5,.5,0.], [0.,0.,0.]])

for budget in (300, 222, 146):
    _, base, f, uv, w = fitted("player", np.zeros(3), 1., budget=budget)
    flipped = base*[-1,1,-1]*100 + [5,3,-4]
    fit, stats = register(flipped, f, base, f, w)
    assert stats["direction"] == -1
    np.testing.assert_allclose(fit, base, atol=1e-10)
    with tempfile.TemporaryDirectory() as tmp:
        folder = Path(tmp)
        for look in ("player", "woman", "local", "street"):
            _, v, faces, _, _ = fitted(look, np.zeros(3), 1., budget=budget)
            text = "".join(f"v {x} {y} {z}\n" for x,y,z in v)
            text += "".join(f"f {a} {b} {c}\n" for a,b,c in faces+1)
            (folder/f"{look}.obj").write_text(text)
        (folder/"z-copy.obj").write_text(text)
        (folder/"empty.obj").write_text("")
        shapes, report = collect(folder, base, f, w)
        assert len(shapes) == 4, report
        assert "duplicate" in report["z-copy.obj"]["rejected"]
        assert "rejected" in report["empty.obj"]
    mean, axes, std = train(shapes, base)
    assert len(axes) == 3 and np.all(std > 0)
    modes = axes.reshape(len(axes), -1)
    centered = (np.array(shapes)-base-mean).reshape(len(shapes), -1)
    np.testing.assert_allclose(centered@modes.T@modes, centered, atol=1e-10)
    for sign in (-1.5, 0., 1.5):
        p, scale = safe_shape(base, f, mean+sign*axes[0]*std[0])
        np.testing.assert_allclose(p[w<1], base[w<1], atol=1e-12)
        assert len(f) == budget and scale > 0
    print(f"PASS: {budget} triangles, reversed input, OBJ filtering, PCA round trip and neck lock")
