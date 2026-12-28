# Living world prototype (throwaway)

Answers issue #14: does the world feel like it kept going when you return from
possessing someone?

Not production code.

## Run

Open `project.godot` in Godot 4.8 and press F5. Closing the window writes frame
times to `results/session.md`.

Automatic check (about 75 s, fullscreen, uncapped, writes `results/check.md`):

    godot --path prototype/world -- --check

## Try it

1. Look around and note where a few of the named villagers are and which way
   they are heading.
2. Possess someone (`F`), walk away, stay a minute or two.
3. Release (`F`) and go back. Does it feel like life went on?
4. `T` shows where the named villagers were when you left.

## What is simulated

100 villagers on random walking in the 100 x 100 m village from #13. The 40
nearest the camera get physics and animation every frame. The rest move every
tick without physics or collision, with legs at 10 Hz. Those out of view or
behind a house keep moving but are not animated.

`L` turns the cheap distant villagers off, `O` turns skipping of unseen
animation off.

Stopgap: a villager blocked for 2 s walks through whoever is in the way. Fine
for now; delete it once villagers have minds (Arc 2) and this no longer happens.
