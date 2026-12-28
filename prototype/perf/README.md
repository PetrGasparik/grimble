# Performance prototype (throwaway)

Answers issue #13: can Godot run 100 villagers at 60 FPS with GDScript, about 40
fully animated near the camera and the rest on cheaper updates?

Not production code.

## Run

Open `project.godot` in Godot 4.8 and press F5 to look at it, or run the
benchmark (about 2.5 minutes, fullscreen, writes `results/results.md`):

    godot --path prototype/perf -- --bench

Keys: `X` cheap-villager mode, `H` their shadows, `O` culling, `1` / `2` 100 or 200 villagers, `F` 40 or all full, `C` overview / close
camera, `S` shadows, `A` animation, `M` movement, `Esc` quit.

## What is simulated

- 100 x 100 m ground, 49 box buildings, navmesh paths between random points.
- Each villager: 49-bone skeleton, skinned mesh in 3 materials, idle/walk blend
  on an AnimationTree.
- Full (the 40 nearest the camera): animated every frame, `move_and_slide` every
  physics tick, casts a shadow.
- Cheap (the rest): no physics, collision or shadow. Three modes: 10 Hz (jerky in
  play); moves every tick with legs at 10 Hz; moves and animates every tick; or moves
  every tick in a standing pose.

Culling: villagers out of view or hidden behind a house keep moving but are not
animated. Distant shadows stop at 80 m.

Not simulated: textures or post-processing, RVO avoidance, needs or AI.
