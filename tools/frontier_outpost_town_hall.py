"""A staffed civilian hall and loading porch for the human outpost."""


def town_hall(art):
    front = 2.06
    opening = 1.12
    art.box("Hall foundation", (0, 0.15, 0), (7.28, 0.30, 4.48), "deep stone", 0.068)
    art.box("Main hall rear volume", (0, 1.74, -0.54), (6.96, 2.89, 3.10), "mortar", 0.055)
    art.box("Hall entrance recess", (0, 1.46, 1.04), (2.44, 2.36, 0.14), "pitch", 0.028)
    for side in (-1, 1):
        art.box("Hall front wing", (side * 2.28, 1.73, 1.53), (2.34, 2.87, 1.12), "mortar", 0.055)
    art.box("Stonework above the entrance", (0, 2.94, 1.55), (2.40, 0.45, 1.10), "sandstone", 0.06)

    stone = ("sandstone", "light stone", "stone gray")
    for row in range(6):
        y = 0.55 + row * 0.43
        for side in (-1, 1):
            for column in range(3):
                x = side * (1.52 + column * 0.76)
                art.box("Hall facade ashlar", (x, y, front), (0.73, 0.405, 0.18),
                        stone[(row + column) % len(stone)], 0.035)
            for column in range(5):
                depth = -1.66 + column * 0.80
                art.box("Hall return ashlar", (side * 3.48, y, depth), (0.18, 0.405, 0.774),
                        stone[(row + column + 1) % len(stone)], 0.034)

    art.box("Wood lintel over double doors", (0, 2.66, front + 0.08), (2.76, 0.26, 0.34), "beam", 0.045)
    art.box("Hall timber cornice", (0, 3.18, 0), (7.16, 0.20, 4.26), "beam", 0.048)
    for side in (-1, 1):
        art.box("Civic doorway stone post", (side * 1.25, 1.49, front + 0.06),
                (0.37, 2.37, 0.43), "light stone", 0.069)
        art.box("Civic doorway post footing", (side * 1.25, 0.45, front + 0.07),
                (0.55, 0.44, 0.53), "stone gray", 0.042)
        art.box("Open oak door leaf", (side * opening, 1.44, 2.24), (0.13, 2.04, 0.86), "oak", 0.032)
        for y in (0.77, 1.99):
            art.box("Iron band on open door", (side * (opening - 0.076), y, 2.24),
                    (0.055, 0.095, 0.81), "iron", 0.012)
        art.window(side * 2.38, 1.91, front + 0.105, 0.95, 0.79)
        art.lantern(side * 1.58, 2.33, front + 0.24)

    art.roof(0, 3.28, 0, 7.82, 4.92, 1.12, 4.82)

    # The broad second-storey office and its lanterns give the hall a civic roofline.
    office_depth = -0.36
    art.box("Raised civic office", (0, 4.45, office_depth), (2.88, 1.40, 2.08), "plaster", 0.07)
    art.box("Office timber sill", (0, 4.02, office_depth), (3.02, 0.23, 2.13), "beam", 0.036)
    for side in (-1, 1):
        for depth in (office_depth - 0.99, office_depth + 0.99):
            art.box("Office corner timber", (side * 1.36, 4.62, depth),
                    (0.19, 1.12, 0.19), "beam", 0.028)
        art.window(side * 0.69, 4.71, office_depth + 1.07, 0.66, 0.52)
    art.box("Office upper tie", (0, 5.14, office_depth), (2.99, 0.19, 2.14), "beam", 0.032)
    art.roof(0, 5.25, office_depth, 3.38, 2.55, 0.72, 1.66)
    art.banner(1.97, 2.85, front + 0.22, 0.49, 0.90)

    # Threshold and landing leave a clear path from the doors to the front.
    art.box("Hall loading porch stonework", (0.52, 0.17, 2.55), (6.07, 0.34, 1.09), "stone gray", 0.06)
    for i in range(6):
        x = -1.95 + i * 0.99
        art.box("Loading porch flagstone", (x, 0.339, 2.56), (0.949, 0.045, 1.055),
                stone[i % len(stone)], 0.022)
    art.box("Wide first step", (0, 0.08, 3.29), (2.88, 0.16, 0.59), "deep stone", 0.044)
    art.box("Wide second step", (0, 0.185, 3.06), (2.71, 0.19, 0.48), "sandstone", 0.042)

    art.box("Dispatch crate skid", (2.49, 0.40, 2.58), (1.34, 0.12, 0.84), "beam", 0.026)
    art.crate(2.24, 0.46, 2.60, 0.67, 0.51, 0.62)
    art.crate(2.87, 0.46, 2.64, 0.53, 0.44, 0.53)
    art.crate(2.27, 0.99, 2.57, 0.49, 0.35, 0.46)
    art.barrel(3.42, 3.15, 0.27, 0.74)
