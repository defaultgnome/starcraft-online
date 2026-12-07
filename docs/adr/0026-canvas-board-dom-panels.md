# Canvas for the board, DOM for everything else

Only what is on the map (bases, terrain, templates, overlays) is drawn, on a hand-written Canvas 2D. Side panels, match bar, action bar, prompts, dice tray and chat are DOM (Solid + theme classes). This keeps the handoff's components usable as they are and keeps the UI accessible; canvas is used only where it pays off. WebGL only if profiling demands it.
