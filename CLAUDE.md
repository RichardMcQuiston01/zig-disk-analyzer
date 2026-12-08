# Notes for Claude

## UI buttons

- **Screens and panels:** use `toolButton` (in `src/ui.zig`) with an icon from `src/icons.zig`. Don't use plain `button`. This applies to Close, Search, Open Folder, Show, Delete and the like.
  - `toolButton` follows the **Button type** setting (icon, text, or both), so the icon never overrides the user's choice.
  - Give it a `tip` for when only the icon shows.
- **New icons:** reuse an existing icon where its picture fits (`.analyze` is a magnifying glass, used for Search). If none fits, add one to `src/icons.zig`. Draw it with lines, arcs, dots and arrowheads in the unit square, add a comment saying what it shows, and keep the test there passing.
- **Exceptions that stay text-only (`button` / `styledButton`):**
  - Confirmation prompts and small modal dialogs: Cancel, Keep, Skip, Replace.
  - Red `.danger` confirm buttons such as "Move to Recycle Bin".

## Keyboard focus

- **Every clickable control must join the Tab order.** Call `self.focusable(rect, enabled)` each frame the control is drawn, and treat `.pressed` like a click. Call it before any short-circuit, so the count of controls stays the same from frame to frame.
  - `button`, `styledButton`, `toolButton`, `boxButton`, segmented controls, chips, tabs and steppers already do this.
  - `.focused` lets a control look as it does under the mouse.
- **Scrolling lists in dialogs:** call `keyScroll(&state.scroll, list.height)` next to the mouse-wheel line, so Page Up, Page Down, Home and End work.
- **Enter:** a screen-wide Enter shortcut should step aside while `self.hasFocus()` is true.

## Builds

- The code must build with both Zig 0.16 and 0.17.
- Before a pull request, run:
  - `zig build test`
  - `zig build -Dtarget=x86_64-windows-gnu`
