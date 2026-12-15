"""Silhouette-first hero and scout meshes for the frontier preview."""

from math import cos, sin


def _volume(art, name, sections, material):
    """Join chamfered cross-sections given as (y, x, depth, width, thickness)."""
    vertices = []
    for y, x, depth, width, thickness in sections:
        for across, along in (
            (-0.34, -0.5), (0.34, -0.5), (0.5, -0.34), (0.5, 0.34),
            (0.34, 0.5), (-0.34, 0.5), (-0.5, 0.34), (-0.5, -0.34),
        ):
            vertices.append(art.point(x + across * width, y, depth + along * thickness))
    last = len(vertices) - 8
    faces = [tuple(range(8)), tuple(range(last, last + 8))]
    for base in range(0, last, 8):
        for i in range(8):
            following = (i + 1) % 8
            faces.append((base + i, base + following, base + following + 8, base + i + 8))
    art.make_mesh(name, vertices, faces, material)


def mountain_king(art):
    """A low vanguard hero leaning into a charge with his hammer out front."""
    box = art.box
    beam = art.beam

    for side in (-1, 1):
        x = side * 0.45
        depth = 0.04 + side * 0.17
        box("Wide planted boot", (x, 0.135, depth + 0.09),
            (0.42, 0.27, 0.63), "unit leather", 0.065)
        box("Steel boot cap", (x, 0.165, depth + 0.30),
            (0.43, 0.24, 0.26), "unit steel dark", 0.065)
        beam("Braced armored leg", (x, 0.27, depth), (-0.07 + side * 0.26, 0.82, 0),
             0.33, 0.36, "unit cloth dark")

    _volume(art, "Broad tapered cuirass", [
        (0.66, -0.07, 0, 0.79, 0.53),
        (1.09, -0.05, 0.02, 1.02, 0.66),
        (1.45, 0.05, 0.05, 1.19, 0.62),
        (1.60, 0.11, 0.07, 0.91, 0.52),
    ], "unit steel dark")
    art.solid("Sloped chest plane", [(-0.45, 1.43), (0.41, 1.43), (0.44, 1.24),
              (0.23, 0.96), (-0.40, 0.96), (-0.57, 1.24)], 0.41, 0.30, "unit steel", 0.04)
    art.solid("Teal half-cloak", [(-0.50, 1.56), (-0.23, 1.55), (-0.13, 1.12),
              (-0.20, 0.49), (-0.63, 0.42), (-0.76, 0.61)], -0.23, -0.45, "roof", 0.02)
    art.solid("Teal belt pennant", [(-0.32, 0.87), (0.17, 0.87), (0.16, 0.48),
              (-0.09, 0.39), (-0.31, 0.50)], 0.31, 0.21, "cloth", 0.018)
    box("Broad belt", (-0.08, 0.84, 0.09), (0.82, 0.16, 0.55), "unit leather")
    box("Warm bronze buckle", (-0.07, 0.85, 0.402), (0.23, 0.15, 0.08), "brass", 0.022)

    beam("Arm carrying hammer", (0.53, 1.42, 0.09), (1.09, 1.16, 0.29),
         0.30, 0.32, "unit steel dark")
    box("Hammer gauntlet", (1.18, 1.15, 0.31),
        (0.29, 0.26, 0.29), "unit steel light", 0.05)
    beam("Free arm", (-0.53, 1.41, 0.02), (-0.74, 0.96, 0.25), 0.29, 0.33, "unit steel")
    box("Free gauntlet", (-0.74, 0.95, 0.24),
        (0.29, 0.24, 0.34), "unit steel dark", 0.052)
    box("Wide left shoulder", (-0.56, 1.47, 0.03),
        (0.48, 0.33, 0.55), "unit steel light", 0.091)
    box("Wide right shoulder", (0.56, 1.47, 0.09),
        (0.48, 0.33, 0.55), "unit steel light", 0.091)

    _volume(art, "Hero head", [
        (1.49, 0.02, 0.10, 0.39, 0.36),
        (1.67, 0.08, 0.14, 0.54, 0.52),
        (1.95, 0.12, 0.09, 0.49, 0.46),
    ], "unit skin")
    art.solid("Wedge beard", [(-0.17, 1.74), (0.35, 1.75), (0.33, 1.56),
              (0.16, 1.38), (-0.09, 1.39), (-0.22, 1.53)], 0.44, 0.25, "unit hair", 0.027)
    box("Broad nose", (0.22, 1.77, 0.39), (0.15, 0.14, 0.13), "unit skin", 0.036)
    _volume(art, "Low angular helmet", [
        (1.81, 0.12, 0.08, 0.61, 0.56),
        (2.02, 0.14, 0.08, 0.57, 0.51),
        (2.16, 0.15, 0.07, 0.39, 0.35),
    ], "unit steel")
    box("Bronze helmet brow", (0.14, 1.86, 0.343),
        (0.56, 0.085, 0.11), "brass", 0.023)

    hammer_x, hammer_depth = 1.18, 0.31
    box("Straight hammer haft", (hammer_x, 1.18, hammer_depth),
        (0.15, 0.86, 0.16), "unit leather", 0.024)
    # Face the hammer toward the bake camera so its long edge reads horizontally on screen.
    for name, across, height, depth, size, material, bevel in (
        ("Forged hammer head", 0.0, 1.65, 0.0, (0.89, 0.43, 0.51), "unit steel", 0.094),
        ("Light hammer striker", 0.39, 1.65, 0.0, (0.23, 0.51, 0.56), "unit steel light", 0.075),
        ("Hammer back weight", -0.39, 1.65, 0.0, (0.20, 0.50, 0.55), "unit steel dark", 0.062),
        ("Bronze hammer face plate", 0.0, 1.65, 0.251, (0.42, 0.32, 0.06), "brass", 0.04),
        ("Teal hammer insert", 0.0, 1.65, 0.284, (0.30, 0.21, 0.043), "roof middle", 0.028),
        ("Bronze hammer ferrule", 0.0, 1.43, 0.0, (0.23, 0.12, 0.24), "brass", 0.032),
    ):
        x = hammer_x + across * cos(art.YAW) + depth * sin(art.YAW)
        z = hammer_depth - across * sin(art.YAW) + depth * cos(art.YAW)
        box(name, (x, height, z), size, material, bevel).rotation_euler.z = art.YAW


def headhunter(art):
    """A forward-leaning javelin thrower balancing a raised one-handed grip."""
    box = art.box
    beam = art.beam

    box("Forward boot", (0.34, 0.105, 0.15), (0.27, 0.21, 0.40), "unit leather", 0.049)
    box("Rear boot", (-0.34, 0.105, -0.18), (0.27, 0.21, 0.39), "unit leather", 0.049)
    beam("Forward shin", (0.34, 0.19, 0.10), (0.28, 0.62, 0.22),
         0.20, 0.23, "unit olive")
    beam("Forward thigh", (0.28, 0.62, 0.22), (-0.08, 0.91, 0.04),
         0.26, 0.26, "unit cloth dark")
    beam("Braced rear leg", (-0.32, 0.17, -0.15), (-0.21, 0.86, -0.02),
         0.21, 0.23, "unit cloth dark")
    _volume(art, "Lean forward torso", [
        (0.76, -0.14, 0, 0.47, 0.36),
        (1.16, -0.045, -0.015, 0.52, 0.34),
        (1.47, 0.10, 0, 0.64, 0.43),
        (1.59, 0.13, 0.012, 0.46, 0.35),
    ], "unit rust")
    beam("Pale shoulder wrap", (-0.22, 1.45, 0.20), (0.20, 0.94, 0.21),
         0.20, 0.10, "linen")
    box("Scout belt", (-0.11, 0.91, 0.04), (0.53, 0.13, 0.42), "unit leather", 0.033)
    art.solid("Triangular hip cloth", [(-0.39, 0.92), (-0.04, 0.87), (0.02, 0.68),
              (-0.31, 0.52)], 0.24, 0.16, "unit rust", 0.014)

    beam("Loaded throwing arm", (-0.17, 1.44, 0.04), (-0.44, 1.59, 0.14),
         0.20, 0.24, "unit olive")
    beam("Raised throwing forearm", (-0.44, 1.59, 0.14), (-0.32, 1.97, 0.39),
         0.18, 0.20, "unit olive")
    box("Javelin throwing grip", (-0.32, 1.99, 0.40),
        (0.22, 0.19, 0.24), "unit olive", 0.05)
    beam("Counterbalancing upper arm", (0.34, 1.42, 0.03), (0.59, 1.28, 0.13),
         0.20, 0.24, "unit olive")
    beam("Counterbalancing forearm", (0.59, 1.28, 0.13), (0.83, 1.35, 0.26),
         0.17, 0.19, "unit olive")
    box("Open balancing hand", (0.88, 1.35, 0.26),
        (0.17, 0.15, 0.20), "unit olive", 0.05)
    art.solid("Asymmetrical rawhide shoulder", [(-0.38, 1.46), (-0.11, 1.60),
              (-0.02, 1.45), (-0.12, 1.18), (-0.31, 1.27)], 0.25, 0.04, "unit leather", 0.018)
    beam("Bone clasp on hide", (-0.31, 1.42, 0.269), (-0.13, 1.49, 0.269),
         0.085, 0.066, "unit bone")

    _volume(art, "Forward tapered head", [
        (1.52, 0.17, 0.08, 0.28, 0.35),
        (1.66, 0.21, 0.09, 0.48, 0.43),
        (1.92, 0.24, 0.05, 0.41, 0.39),
        (2.00, 0.22, 0.03, 0.25, 0.28),
    ], "unit olive")
    art.solid("Swept rear ear", [(-0.04, 1.70), (-0.23, 1.96), (0.06, 1.85)],
              0.14, 0.035, "unit olive", 0.008)
    art.solid("Swept visible ear", [(0.34, 1.68), (0.54, 1.86), (0.37, 1.90)],
              0.15, 0.025, "unit olive", 0.008)
    box("Broad muzzle", (0.29, 1.68, 0.275), (0.32, 0.18, 0.19), "unit olive", 0.04)
    art.solid("Dark tied hood", [(0.00, 1.87), (0.07, 2.03), (0.22, 2.12),
              (0.37, 2.05), (0.40, 1.88)], 0.145, -0.15, "unit cloth dark", 0.035)
    art.solid("Rust hood tie", [(-0.03, 1.90), (-0.17, 2.04), (-0.35, 2.04),
              (-0.11, 1.83)], 0.095, -0.025, "unit rust", 0.018)

    beam("Raised ash javelin shaft", (-1.34, 1.75, 0.40), (1.08, 2.30, 0.40),
         0.107, 0.107, "oak")
    beam("Pale javelin binding", (0.89, 2.25, 0.40), (1.13, 2.31, 0.40),
         0.143, 0.143, "linen")
    art.solid("Knapped bone javelin point", [(1.06, 2.25), (1.02, 2.43), (1.67, 2.47),
              (1.20, 2.24), (1.10, 2.18)], 0.45, 0.35, "unit bone", 0.019)
    beam("Bound spare shaft on hip", (-0.45, 0.67, -0.22), (-0.71, 1.46, -0.24),
         0.082, 0.092, "oak")
    beam("Spare shaft bone head", (-0.71, 1.46, -0.24), (-0.80, 1.70, -0.24),
         0.128, 0.082, "unit bone")


def grunt(art):
    """A braced axe infantryman with a broad chest and bare forearms."""
    box = art.box
    beam = art.beam

    for side, depth in ((-1, -0.12), (1, 0.12)):
        x = side * 0.48
        box("Wide leather boot", (x, 0.125, depth + 0.13),
            (0.39, 0.25, 0.61), "unit leather", 0.063)
        beam("Bent braced shin", (x, 0.22, depth), (x * 0.96, 0.57, depth + 0.15),
             0.27, 0.31, "unit cloth dark")
        beam("Bent braced thigh", (x * 0.96, 0.57, depth + 0.15), (x * 0.57, 0.94, 0),
             0.38, 0.41, "unit leather")
        box("Rough bound knee", (x * 0.96, 0.56, depth + 0.24),
            (0.30, 0.26, 0.18), "unit steel dark", 0.053)

    _volume(art, "Muscular bare torso", [
        (0.84, 0, 0, 0.69, 0.45),
        (1.10, 0, 0.05, 0.87, 0.56),
        (1.47, 0.01, 0.02, 1.21, 0.65),
        (1.71, 0.02, -0.04, 1.15, 0.55),
        (1.85, 0.01, -0.04, 0.60, 0.43),
    ], "unit olive")
    box("Wide leather waist wrap", (0, 0.93, 0.08), (0.76, 0.17, 0.57), "unit leather", 0.043)
    art.solid("Rust hide apron", [(-0.30, 0.91), (0.27, 0.91), (0.22, 0.61),
              (0.03, 0.47), (-0.22, 0.57)], 0.36, 0.21, "unit rust", 0.027)
    beam("Rough diagonal harness", (-0.38, 1.72, 0.30), (0.30, 0.96, 0.35),
         0.21, 0.096, "unit leather")
    box("Bone harness toggle", (-0.17, 1.49, 0.375), (0.19, 0.12, 0.094), "unit bone", 0.035)
    box("Dark left shoulder plate", (-0.58, 1.72, -0.03),
        (0.57, 0.32, 0.60), "unit steel dark", 0.094)
    box("Worn iron plate rim", (-0.59, 1.69, 0.255),
        (0.41, 0.19, 0.089), "unit steel", 0.038)
    box("Light rawhide shoulder stop", (0.58, 1.70, -0.025),
        (0.42, 0.25, 0.56), "unit leather", 0.086)
    art.solid("Bone shoulder tab", [(-0.78, 1.75), (-0.70, 1.89), (-0.60, 1.93),
              (-0.57, 1.73)], 0.16, -0.05, "unit bone", 0.022)

    beam("Left upper arm", (-0.64, 1.61, -0.01), (-0.88, 1.16, 0.20),
         0.40, 0.43, "unit olive")
    beam("Brawny left forearm", (-0.88, 1.16, 0.20), (-0.50, 0.83, 0.53),
         0.33, 0.36, "unit olive")
    beam("Right upper arm", (0.59, 1.62, -0.01), (0.89, 1.19, 0.16),
         0.40, 0.43, "unit olive")
    beam("Brawny right forearm", (0.89, 1.19, 0.16), (0.44, 1.29, 0.57),
         0.33, 0.37, "unit olive")
    box("Low wrapped axe grip", (-0.50, 0.83, 0.55),
        (0.25, 0.22, 0.28), "unit leather", 0.048)
    box("High bare axe grip", (0.44, 1.29, 0.56),
        (0.26, 0.23, 0.28), "unit olive", 0.055)

    _volume(art, "Heavy jaw and head", [
        (1.71, 0.01, 0.04, 0.44, 0.36),
        (1.85, 0.03, 0.09, 0.59, 0.51),
        (2.06, 0.05, 0.04, 0.53, 0.46),
        (2.20, 0.03, 0, 0.32, 0.33),
    ], "unit olive")
    art.solid("Cropped coarse hair", [(-0.21, 2.03), (-0.10, 2.24), (0.07, 2.26),
              (0.22, 2.15), (0.24, 2.00)], 0.08, -0.25, "unit hair", 0.026)
    box("Muzzle", (0.06, 1.87, 0.33), (0.40, 0.19, 0.17), "unit olive", 0.054)
    art.solid("Left tusk", [(-0.12, 1.83), (-0.16, 2.01), (-0.035, 1.89)],
              0.44, 0.34, "unit bone", 0.014)
    art.solid("Right tusk", [(0.20, 1.83), (0.26, 2.01), (0.30, 1.88)],
              0.44, 0.34, "unit bone", 0.014)

    beam("Cross-body axe haft", (-0.97, 0.62, 0.57), (1.08, 1.60, 0.56),
         0.125, 0.14, "oak")
    box("Dark axe socket", (1.03, 1.58, 0.56), (0.22, 0.25, 0.26), "unit steel dark", 0.039)
    art.solid("Broad chipped axe blade", [(0.97, 1.66), (1.30, 1.79), (1.56, 2.02),
              (1.70, 1.77), (1.63, 1.68), (1.73, 1.59), (1.65, 1.35),
              (1.44, 1.21), (1.15, 1.42), (0.97, 1.48)], 0.66, 0.46, "unit steel dark", 0.035)
    art.solid("Bright worn axe edge", [(1.56, 1.98), (1.68, 1.77), (1.61, 1.68),
              (1.71, 1.59), (1.63, 1.36), (1.44, 1.24), (1.40, 1.39),
              (1.55, 1.54), (1.49, 1.68)], 0.681, 0.649, "unit steel light", 0.013)
