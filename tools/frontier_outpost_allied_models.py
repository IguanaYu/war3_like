"""Editable front-line footman and working peasant for the outpost preview."""


def footman(art):
    """A recruit on gate duty with regulation sword and shield."""
    for x, depth in ((-0.24, -0.08), (0.25, 0.13)):
        art.box("Squared guard boot", (x, 0.11, depth + 0.08), (0.35, 0.22, 0.51), "unit leather", 0.045)
        art.beam("Guard leg", (x, 0.17, depth), (x * 0.79, 0.91, 0), 0.26, 0.29, "unit cloth dark")
        art.box("Knee and shin plate", (x, 0.43, depth + 0.12), (0.27, 0.46, 0.14), "unit steel", 0.046)

    art.box("Cuirass core", (0, 1.28, 0), (0.68, 0.83, 0.45), "unit steel dark", 0.09)
    breastplate = [(-0.32, 1.54), (-0.26, 1.18), (-0.16, 1.00), (0.18, 1.00), (0.33, 1.30),
                   (0.32, 1.57), (0.19, 1.68), (-0.19, 1.68)]
    art.solid("Guard breastplate", breastplate, 0.30, 0.11, "unit steel", 0.065)
    art.box("Guard waist belt", (0, 0.96, 0), (0.62, 0.14, 0.50), "unit leather", 0.035)
    art.solid("Teal split coat", [(-0.28, 0.90), (-0.34, 0.68), (-0.06, 0.65), (0.01, 0.76),
                                 (0.08, 0.65), (0.29, 0.68), (0.26, 0.90)],
              0.28, -0.19, "cloth", 0.028)
    art.beam("Sword arm upper", (-0.31, 1.56, 0), (-0.48, 1.27, 0.05), 0.26, 0.25, "unit cloth dark")
    art.beam("Sword arm lower", (-0.48, 1.27, 0.05), (-0.58, 1.02, 0.19), 0.21, 0.21, "unit steel")
    art.beam("Shield arm", (0.32, 1.53, 0), (0.50, 1.22, 0.41), 0.24, 0.25, "unit steel dark")
    for x in (-0.41, 0.41):
        art.box("Padded plate shoulder", (x, 1.57, 0.03), (0.31, 0.27, 0.47), "unit steel light", 0.074)
    art.box("Sword grip glove", (-0.60, 1.03, 0.22), (0.21, 0.23, 0.23), "unit leather", 0.047)

    art.cylinder("Guard neck", (0, 1.72, 0.01), 0.11, 0.17, "unit skin shadow", 8)
    art.box("Guard face", (0, 1.86, 0.10), (0.34, 0.37, 0.36), "unit skin", 0.065)
    art.cylinder("Helmet skirt", (0, 1.99, 0.01), 0.255, 0.22, "unit steel dark", 8, radius_top=0.232)
    art.cylinder("Helmet crown", (0, 2.12, 0.01), 0.232, 0.13, "unit steel", 8, radius_top=0.138)
    art.box("Helmet brow", (0, 1.96, 0.225), (0.40, 0.10, 0.12), "unit steel light", 0.027)
    art.box("Helmet cheek plate", (0.18, 1.87, 0.145), (0.13, 0.21, 0.22), "unit steel", 0.026)

    # The shield stays outside the torso silhouette and covers most of the right side.
    rim = [(0.24, 1.75), (0.94, 1.75), (1.02, 1.66), (1.00, 0.86),
           (0.90, 0.58), (0.59, 0.46), (0.31, 0.55), (0.22, 0.70)]
    panel = [(0.30, 1.65), (0.90, 1.65), (0.93, 1.60), (0.91, 0.87),
             (0.83, 0.65), (0.59, 0.54), (0.36, 0.62), (0.30, 0.73)]
    art.solid("Standard-issue shield rim", rim, 0.57, 0.41, "unit steel", 0.042)
    art.solid("Tall shield teal face", panel, 0.602, 0.53, "roof", 0.027)
    art.solid("Shield brass reinforcing bar", [(0.55, 1.58), (0.69, 1.58), (0.67, 0.71), (0.53, 0.70)],
              0.63, 0.59, "brass", 0.017)
    art.box("Shield boss", (0.60, 1.22, 0.626), (0.27, 0.20, 0.10), "unit steel light", 0.035)

    # A straight blade in a ready carry separates from the shoulder at game size.
    blade = [(-0.79, 1.15), (-0.60, 1.22), (-0.89, 2.00), (-1.05, 2.16), (-1.07, 1.94)]
    art.solid("Regulation straight sword", blade, 0.30, 0.19, "unit steel light", 0.022)
    art.beam("Sword grip", (-0.57, 0.91, 0.245), (-0.69, 1.22, 0.245), 0.12, 0.13, "unit leather")
    art.beam("Sword crossguard", (-0.89, 1.10, 0.255), (-0.51, 1.25, 0.255), 0.10, 0.13, "brass")
    art.box("Sword pommel", (-0.56, 0.91, 0.244), (0.15, 0.12, 0.14), "unit steel", 0.028)


def peasant(art):
    """A forward-leaning crew worker with a heavy pick and repair supplies."""
    for x, depth in ((-0.18, -0.15), (0.24, 0.18)):
        art.box("Worker boot", (x, 0.09, depth + 0.08), (0.29, 0.18, 0.42), "unit leather", 0.044)
        art.beam("Worker trouser cuff", (x, 0.11, depth), (x * 0.74, 0.56, 0.09), 0.23, 0.26, "unit cloth dark")
        art.beam("Worker thigh", (x * 0.74, 0.48, 0.09), (x * 0.60, 0.92, 0.03),
                 0.27, 0.30, "unit cloth dark")

    art.beam("Forward-leaning worker torso", (0.01, 0.83, 0.01), (0.13, 1.45, 0.19),
             0.56, 0.40, "unit cloth dark")
    apron = [(-0.18, 1.40), (-0.27, 1.26), (-0.28, 1.03), (-0.30, 0.74),
             (-0.02, 0.63), (0.25, 0.72), (0.28, 1.02), (0.25, 1.37)]
    art.solid("Light leather repair apron", apron, 0.334, 0.22, "pale oak", 0.035)
    art.box("Worker belt", (0.02, 1.02, 0.026), (0.59, 0.12, 0.64), "unit leather", 0.023)
    art.box("Belt tool pouch", (0.28, 0.90, 0.32), (0.22, 0.25, 0.20), "oak", 0.042)

    art.box("Heavy repair kit", (-0.39, 1.12, -0.27), (0.63, 0.56, 0.47), "unit leather", 0.072)
    art.box("Repair-kit canvas flap", (-0.40, 1.35, -0.29), (0.62, 0.16, 0.48), "linen", 0.055)
    art.beam("Packed timber brace", (-0.57, 1.41, -0.38), (0.01, 1.50, -0.35),
             0.22, 0.22, "linen")
    art.beam("Supply pack front strap", (-0.19, 1.42, 0.32), (-0.12, 1.03, 0.37),
             0.105, 0.08, "unit leather")

    art.cylinder("Worker neck", (0.16, 1.48, 0.22), 0.092, 0.16, "unit skin shadow", 8)
    art.box("Worker head", (0.17, 1.64, 0.24), (0.33, 0.36, 0.35), "unit skin", 0.063)
    art.box("Hair under cap", (0.16, 1.67, 0.105), (0.36, 0.29, 0.16), "unit hair", 0.048)
    art.box("Worker brow", (0.19, 1.68, 0.413), (0.28, 0.067, 0.042), "unit skin shadow", 0.015)
    art.box("Worker cheek", (0.21, 1.58, 0.40), (0.18, 0.12, 0.10), "unit skin", 0.023)
    art.cylinder("Padded work-cap band", (0.16, 1.80, 0.21), 0.245, 0.11, "unit cloth dark", 8)
    art.cylinder("Tan protective work cap", (0.15, 1.90, 0.21), 0.228, 0.16, "linen", 8, radius_top=0.152)
    art.box("Short cap visor", (0.16, 1.80, 0.42), (0.39, 0.08, 0.17), "oak light", 0.024)

    art.beam("Worker free upper arm", (-0.21, 1.39, 0.16), (-0.36, 1.15, 0.23),
             0.23, 0.22, "cloth")
    art.box("Worker free rolled cuff", (-0.34, 1.19, 0.24), (0.24, 0.12, 0.23), "linen", 0.032)
    art.beam("Worker bare free forearm", (-0.36, 1.15, 0.23), (-0.28, 1.01, 0.45),
             0.17, 0.17, "unit skin")
    art.beam("Worker tool upper arm", (0.37, 1.37, 0.19), (0.44, 1.19, 0.40),
             0.23, 0.22, "cloth")
    art.box("Worker tool rolled cuff", (0.43, 1.22, 0.38), (0.24, 0.12, 0.23), "linen", 0.032)
    art.beam("Worker bare tool forearm", (0.44, 1.19, 0.40), (0.58, 1.31, 0.51),
             0.17, 0.17, "unit skin")
    art.box("Worker hand on pick", (0.57, 1.31, 0.53), (0.19, 0.16, 0.18),
            "unit skin shadow", 0.039)

    # Offset the pick from the head so its downward-pointing profile remains readable.
    art.beam("Heavy pick haft", (0.36, 0.48, 0.49), (0.75, 1.77, 0.50), 0.13, 0.14, "oak")
    pick = [(0.37, 1.85), (0.59, 1.97), (0.79, 1.98), (1.08, 1.85), (1.21, 1.54),
            (0.98, 1.64), (0.75, 1.74), (0.55, 1.68), (0.45, 1.55)]
    art.solid("Heavy curved steel pick head", pick, 0.608, 0.39, "unit steel light", 0.026)
    art.box("Dark pick socket", (0.754, 1.78, 0.49), (0.21, 0.24, 0.26), "unit steel dark", 0.032)


def rifleman(art):
    """A steady ranged unit with a wood-stocked frontier long gun."""
    for x, depth in ((-0.23, -0.11), (0.28, 0.12)):
        art.box("Rifleman boot", (x, 0.10, depth + 0.09), (0.32, 0.20, 0.47), "unit leather", 0.044)
        art.beam("Rifleman lower leg", (x, 0.16, depth), (x * 0.83, 0.61, depth * 0.55),
                 0.25, 0.27, "unit cloth dark")
        art.beam("Rifleman thigh", (x * 0.83, 0.60, depth * 0.55), (x * 0.66, 0.97, 0.01),
                 0.27, 0.28, "unit cloth dark")

    art.box("Teal rifleman coat", (0.01, 1.22, 0.02), (0.64, 0.76, 0.44), "cloth", 0.086)
    art.solid("Front coat tails", [(-0.28, 1.02), (0.27, 1.02), (0.34, 0.72),
                                 (0.07, 0.72), (0.00, 0.83), (-0.09, 0.72), (-0.34, 0.73)],
              0.23, -0.18, "roof", 0.025)
    art.box("Rifleman leather belt", (0, 1.00, 0.015), (0.62, 0.11, 0.46), "unit leather", 0.023)
    art.box("Wood-framed leather satchel", (-0.34, 1.03, -0.08), (0.25, 0.28, 0.30),
            "unit leather", 0.045)
    art.box("Warm collar", (0.035, 1.58, 0.13), (0.39, 0.12, 0.31), "linen", 0.028)
    art.box("Rifleman face", (0.08, 1.77, 0.15), (0.35, 0.33, 0.36), "unit skin", 0.062)
    art.box("Rifleman hair", (0.07, 1.77, -0.004), (0.36, 0.30, 0.17), "unit hair", 0.049)
    art.cylinder("Low cap brim", (0.06, 1.90, 0.13), 0.272, 0.084, "unit steel dark", 8)
    art.cylinder("Pale steel cap", (0.065, 1.98, 0.12), 0.222, 0.122, "unit steel", 8, radius_top=0.127)

    # The arms cradle the stock across the coat, leaving its long profile clear.
    art.beam("Back arm sleeve", (-0.27, 1.50, 0.02), (-0.39, 1.22, 0.29), 0.235, 0.235, "roof")
    art.beam("Back arm cuff", (-0.39, 1.22, 0.29), (-0.25, 1.34, 0.52), 0.175, 0.17, "linen")
    art.beam("Support arm sleeve", (0.28, 1.48, 0.015), (0.33, 1.22, 0.31), 0.23, 0.23, "roof")
    art.beam("Support arm cuff", (0.33, 1.22, 0.31), (0.57, 1.39, 0.51), 0.175, 0.17, "linen")
    stock = [(-0.55, 1.48), (-0.48, 1.26), (-0.19, 1.33), (0.13, 1.39),
             (0.76, 1.43), (0.75, 1.58), (0.07, 1.52), (-0.31, 1.50)]
    art.solid("Carved teak gun stock", stock, 0.629, 0.444, "oak light", 0.033)
    art.beam("Pale steel barrel", (-0.25, 1.53, 0.537), (1.28, 1.655, 0.537),
             0.12, 0.14, "unit steel light")
    art.beam("Dark barrel underside", (0.68, 1.52, 0.536), (1.28, 1.585, 0.536),
             0.074, 0.13, "unit steel")
    art.box("Warm stock band", (0.72, 1.543, 0.54), (0.118, 0.221, 0.211), "brass", 0.021)
    art.box("Rear hand on stock", (-0.24, 1.39, 0.598), (0.19, 0.18, 0.18), "unit skin", 0.044)
    art.box("Support hand under fore-end", (0.57, 1.425, 0.593), (0.21, 0.18, 0.18), "unit skin", 0.045)
