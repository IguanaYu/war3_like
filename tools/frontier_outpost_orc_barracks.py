"""Timber muster hall for the frontier Orc infantry."""


def _roof(art):
    beam = art.beam
    ridge_y = 4.04
    eave_y = 3.09
    ridge_depth = -0.34
    ends = (-3.43, -2.36, -1.15, 0.10, 1.31, 2.46, 3.43)
    colors = (
        "orc hide dark", "orc hide", "orc hide light",
        "orc hide", "orc hide light", "orc hide dark",
    )
    for depth in (-1.95, 1.97):
        for i, (left, right) in enumerate(zip(ends, ends[1:])):
            # The panels overlap under the ribs and leave a continuous roof edge.
            surface = [
                art.point(left, eave_y, depth),
                art.point(right, eave_y, depth),
                art.point(right, ridge_y, ridge_depth),
                art.point(left, ridge_y, ridge_depth),
            ]
            art.roof_panel("Stretched hide roof panel", surface, colors[i], 0.10)
        for x in ends:
            beam("Raised roof rib", (x, eave_y + 0.06, depth),
                 (x, ridge_y + 0.055, ridge_depth), 0.115, 0.135, "beam")
        beam("Thick live-edge eave", (-3.44, eave_y - 0.03, depth),
             (3.44, eave_y - 0.03, depth), 0.24, 0.24, "oak")
    beam("Long roof ridge timber", (-3.49, ridge_y, ridge_depth),
         (3.49, ridge_y, ridge_depth), 0.25, 0.27, "beam")
    for x in (-3.03, 3.03):
        art.box("Ridge binding", (x, ridge_y + 0.025, ridge_depth),
                (0.23, 0.21, 0.28), "unit steel dark", 0.035)


def _axe_rack(art):
    box = art.box
    beam = art.beam
    box("Rack footing", (2.68, 0.12, 2.17), (1.02, 0.24, 0.48), "beam", 0.052)
    for x in (2.27, 3.08):
        beam("Rack upright", (x, 0.17, 2.23), (x, 1.04, 2.17), 0.13, 0.15, "oak")
    beam("Rack rail", (2.20, 0.94, 2.18), (3.13, 0.94, 2.18),
         0.16, 0.14, "oak light")

    for x, y in ((2.40, 1.36), (2.81, 1.53)):
        beam("Spare axe haft", (x + 0.08, 0.20, 2.37), (x, y, 2.14),
             0.09, 0.10, "oak")
        art.solid("Wide iron spare axe", [(x - 0.04, y - 0.09), (x + 0.12, y - 0.03),
                  (x + 0.26, y + 0.10), (x + 0.36, y - 0.11), (x + 0.20, y - 0.27),
                  (x + 0.08, y - 0.16)], 2.22, 2.09, "unit steel", 0.025)
        art.solid("Pale sharpened edge", [(x + 0.26, y + 0.08), (x + 0.35, y - 0.11),
                  (x + 0.20, y - 0.25), (x + 0.20, y - 0.18), (x + 0.29, y - 0.09)],
                  2.23, 2.20, "unit steel light", 0.012)


def orc_barracks(art):
    """Open-front building with space for axe infantry to muster in two ranks."""
    box = art.box
    beam = art.beam

    box("Muster floor", (0, 0.11, 0.10), (5.73, 0.22, 3.72), "deep stone", 0.081)
    box("Broad unobstructed threshold", (0, 0.08, 1.80),
        (4.05, 0.16, 0.76), "oak", 0.064)
    for x in (-1.64, -0.88, 0, 0.88, 1.64):
        box("Worn threshold plank", (x, 0.18, 1.86),
            (0.72, 0.055, 0.60), "pale oak", 0.023)
    box("Shaded back wall", (0, 1.58, -1.48), (5.77, 2.99, 0.38), "pitch", 0.055)
    for side in (-1, 1):
        x = side * 2.49
        box("Heavy timber stone shoe", (x, 0.23, 1.43),
            (0.71, 0.46, 0.73), "deep stone", 0.078)
        beam("Thick split front post", (x, 0.28, 1.43),
             (side * 2.33, 3.21, 1.37), 0.53, 0.62, "oak")
        beam("Heavy rear post", (side * 2.67, 0.18, -1.52),
             (side * 2.58, 3.20, -1.52), 0.46, 0.57, "beam")
        box("Timber side wing", (side * 2.68, 1.54, -0.1),
            (0.29, 2.76, 3.00), "beam", 0.062)
        for i in range(7):
            box("Heavy side plank", (side * 2.85, 1.51, -1.32 + 0.415 * i),
                (0.18, 2.68, 0.391), ("oak", "beam", "oak light")[i % 3], 0.035)
        beam("Cross brace below eave", (side * 2.43, 2.03, 1.58),
             (side * 1.85, 2.98, 1.55), 0.22, 0.24, "beam")
        beam("Long outer side brace", (side * 2.96, 0.64, 1.23),
             (side * 2.96, 2.68, -1.20), 0.20, 0.22, "oak light")
        box("Dark iron post clamp", (x * 0.95, 2.46, 1.44),
            (0.62, 0.24, 0.70), "unit steel dark", 0.047)

    box("Wide opening lintel", (0, 3.00, 1.40), (5.56, 0.47, 0.54), "beam", 0.099)
    beam("Pale exposed lintel edge", (-2.68, 3.02, 1.68),
         (2.68, 3.02, 1.68), 0.16, 0.13, "oak light")
    # Mark the entrance at its outer edge, leaving the middle at full clearance.
    art.solid("Short rust muster pennant", [(-2.95, 2.97), (-2.16, 2.97),
              (-2.19, 1.93), (-2.61, 1.74), (-2.97, 1.96)],
              1.87, 1.75, "orc hide", 0.019)
    art.solid("Painted bone wedge", [(-2.82, 2.38), (-2.56, 2.76), (-2.31, 2.38),
              (-2.40, 2.42), (-2.56, 2.56), (-2.72, 2.41)],
              1.882, 1.863, "orc bone", 0.008)
    beam("Cloth roll at post", (-3.04, 2.93, 1.88),
         (-2.12, 2.93, 1.88), 0.105, 0.11, "unit leather")
    art.cylinder("Scarred practice post", (-2.77, 0.59, 2.18),
                 0.20, 1.16, "oak light", 8, 0.155)
    art.cylinder("Dark trainer binding", (-2.77, 0.76, 2.18),
                 0.207, 0.23, "unit leather", 8, 0.200)
    _axe_rack(art)
    _roof(art)
