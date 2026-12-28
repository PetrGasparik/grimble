# Watch camera prototype (throwaway)

Answers issue #12: how should moving between watching and possessing work?

Not production code. Built for feel, not correctness.

## Run

1. Install Godot 4.8.
2. Open `prototype/watch/project.godot` in Godot and press F5.

## Controls

Watching:

- `W` `A` `S` `D`: fly, `Space` / `Ctrl`: up / down, `Shift`: faster
- Hold right mouse button and move: look around (orbit while following)
- Mouse wheel: move closer / farther
- Left click a villager: follow them, with the camera turning as they turn.
  `V` switches to seeing through their eyes. While following, `W` / `S` move closer or farther, `A` / `D` circle and
  `Space` / `Ctrl` raise or lower. Click empty ground or press `Esc` to stop
- `F` or double click: possess the followed villager (or the one under the mouse)

Possessing:

- `W` / `S`: walk, `A` / `D`: strafe, mouse: turn
- `F`: release
- `V`: third-person / first-person
- Left click: switch straight to the highlighted villager (only with `2` on)
- `Esc`: free the mouse (click to take it back)

Choices to compare (defaults are the verdict on #12: follows the villager, switching off):

- `1`: where the camera goes on release (back to where it was / follows the villager)
- `2`: direct switching on / off
