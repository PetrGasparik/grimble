# Generated village prototype (throwaway)

Answers issue #16: does a generated village work as the place where everything
in Arc 1 happens?

Not production code.

## Run

Open `project.godot` in Godot 4.8 and press F5, or:

    godot --path prototype/village -- --seed=1

`N` / `B` next / previous seed, `R` the same seed again, `P` 24 or 100
villagers, `T` name labels, `G` view after release (same as before / always third
person). Watching and possessing work as in the watch
prototype (#12); `Shift` runs while possessing. The keys are on screen.

## Try it

1. Step through a few seeds with `N` from above. Do they look like villages, and
   different enough? `R` must bring back the same one.
2. Follow someone, then possess them and walk from the square to the mill, the
   smithy and a field. Are the distances right? Is the size of the square?
3. Release and watch them carry on.

## What is generated

The rules from #15, in `layout.gd`. Differences from those rules:

- Houses stand gable end to the square; side on, six did not fit around it.
- The pond follows real Czech village ponds (OpenStreetMap, Vysocina): a stream
  comes in at the narrow end, the pond widens to a straight dam, and below it
  a narrower stream runs on to the edge of the map.
- The mill stands just below the dam, with its wheel in that stream. People can
  walk along the top of the dam.
- The water is always on the west side.

Half the villagers are children, 55 to 82% of a grown-up's height, a little slower,
with the camera at their own eye height.

Villagers mostly walk to a door, workplace or field, sometimes to a random spot.
Off-road ground costs 2.2 times as much as a road, so they prefer roads.

## Checks

    godot --headless --path prototype/village -s check.gd -- 1 50    # many seeds
    godot --headless --path prototype/village -- --sim --seed=3      # possess and release everyone
    godot --path prototype/village -- --shots                        # pictures in results/
    godot --path prototype/village -- --ui                           # wheel, clicking, view on possess
    godot --path prototype/village -- --thumbs                       # villager portraits in results/
    godot --path prototype/village -- --villages                     # seeds 1 to 20 from above, in results/
