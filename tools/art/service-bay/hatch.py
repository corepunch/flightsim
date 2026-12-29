def hatch(m):
    def octagon(width, bottom, top, cut):
        half = width / 2
        return [
            (-half + cut, bottom), (half - cut, bottom),
            (half, bottom + cut), (half, top - cut),
            (half - cut, top), (-half + cut, top),
            (-half, top - cut), (-half, bottom + cut),
        ]

    def plate(material, x, z, width, height, bevel=0.012, y=8.77, depth=0.045):
        m.box(material, (x, y, z), (width, depth, height), bevel)

    def stud(x, z, material="nickel", y=8.77, radius=0.019):
        m.rod(material, (x, y, z), (x, y - 0.021, z), radius, 6)

    m.prism("void", octagon(2.85, 0.015, 2.895, 0.32), 9.020, 0.26, 0.034)
    m.prism("iron", octagon(2.73, 0.035, 2.845, 0.30), 8.917, 0.13, 0.028)
    m.prism("steel", octagon(2.29, 0.165, 2.585, 0.22), 8.855, 0.095, 0.018)
    m.prism("rubber", octagon(2.13, 0.211, 2.543, 0.204), 8.808, 0.073, 0.013)

    seam = [(0.063, 0.23), (0.063, 0.77), (-0.148, 0.98), (-0.148, 1.56),
            (0.157, 1.865), (0.157, 2.16), (-0.035, 2.352), (-0.035, 2.523)]
    left_edge = [(x - 0.023, z) for x, z in seam]
    right_edge = [(x + 0.023, z) for x, z in seam]
    left = [(-0.818, 0.23), *left_edge, (-0.818, 2.523),
            (-1.015, 2.326), (-1.015, 0.427)]
    right = [right_edge[0], (0.818, 0.23), (1.015, 0.427), (1.015, 2.326),
             (0.818, 2.523), *reversed(right_edge[1:])]
    for leaf in (left, right):
        m.prism("ash", leaf, 8.758, 0.068, 0.018)

    plate("steel", 0, 0.114, 1.66, 0.080, y=8.788, depth=0.20)
    for side in (-1, 1):
        for z in (0.49, 0.91, 1.38, 1.86, 2.35):
            stud(side * 1.247, z, y=8.841)
        for z in (0.33, 2.56):
            stud(side * 1.106, z, y=8.842)

        x = side * 0.805
        for z in (0.53, 2.19):
            plate("iron", side * 0.989, z, 0.127, 0.115, y=8.723)
            plate("steel", side * 0.989, z, 0.075, 0.082, y=8.694)
        for z in (0.61, 0.665, 0.72):
            plate("rubber", x, z, 0.205, 0.021, 0.006, y=8.721, depth=0.014)
        for z in (1.085, 1.365):
            plate("iron", side * 0.38, z, 0.085, 0.071, y=8.704)
        m.rod("nickel", (side * 0.38, 8.66, 1.082),
              (side * 0.38, 8.66, 1.368), 0.021)

        lamp_x = side * 0.40
        plate("iron", lamp_x, 2.711, 0.657, 0.130, y=8.812, depth=0.12)
        plate("nickel", lamp_x, 2.711, 0.591, 0.107, y=8.747, depth=0.029)
        plate("lamp", lamp_x, 2.711, 0.543, 0.067, y=8.727, depth=0.022)
        for tip in (-0.298, 0.298):
            stud(lamp_x + tip, 2.711, y=8.744, radius=0.012)

    for x, z in ((0.063, 0.565), (-0.148, 1.515), (0.157, 2.041)):
        plate("void", x, z, 0.218, 0.120, y=8.715)
        plate("steel", x, z, 0.184, 0.089, y=8.686)
        plate("oxide", x + 0.048, z, 0.077, 0.063, 0.008, y=8.657)
        plate("steel", x + 0.074, z + 0.022, 0.018, 0.008, 0.002, y=8.633, depth=0.007)
        stud(x - 0.058, z, y=8.658, radius=0.011)

    for side in (-1, 1):
        x = side * 0.56
        panel = [(x - 0.20, 1.698), (x + 0.20, 1.698),
                 (x + 0.27, 1.768), (x + 0.27, 1.992),
                 (x + 0.20, 2.062), (x - 0.20, 2.062),
                 (x - 0.27, 1.992), (x - 0.27, 1.768)]
        m.prism("iron", panel, 8.725, 0.029, 0.01)
        center_z = 1.88
        inset = [(x + (px - x) * 0.91, center_z + (z - center_z) * 0.87)
                 for px, z in panel]
        m.prism("steel", inset, 8.716, 0.023, 0.008)

    plate("iron", 1.19, 1.52, 0.190, 0.296, y=8.782, depth=0.115)
    plate("void", 1.19, 1.584, 0.108, 0.079, y=8.711, depth=0.041)
    plate("go", 1.19, 1.584, 0.065, 0.025, 0.007, y=8.686, depth=0.015)
    stud(1.19, 1.469, "gold", y=8.716, radius=0.029)
