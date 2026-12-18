# Interface references

What the screen layout language and the skin
(`Sources/Shared/ScreenTree/ScreenTree.h`, `Sources/UI/UISkin.m`,
`Games/Racing/Sources/Racing/UI/ScreenTree.m`) are measured against. The
games are played on a phone in the hand, on a tablet, and on a Mac or a
television from across a room, so the measurements have to hold for a fingertip
and for a screen ten feet away.

## What the code does, and where it comes from

| Piece | What it is | Where it comes from |
|---|---|---|
| A screen is a tree | `Toolbar { Button … }`, `UniformGrid { List … }`: structure in a file, bindings in code, looks in the skin | XAML's split of layout panels, data binding and styles; `UniformGrid` is WPF's panel of equal cells and keeps its name |
| Toolbar | Back leading, the title beside it, actions trailing, one bar at the top | Apple's toolbar: the title of the view, navigation controls, then actions |
| Hit regions | Toolbar buttons are 56 pt tall and at least 48 pt wide; a menu row never shrinks below 44 pt | Apple: a button needs a hit region of at least 44 x 44 pt |
| One filled button | The primary action is filled with the accent and lit; every other control is a tinted outline of the same size | Apple: use a prominent style for the most likely action, one or two per view, and distinguish the preferred choice by style, not size |
| Roles, not styles | A `Button` names a `role` (`back`, `primary`, or none) and an `icon`; it cannot name a colour or a size | Apple's button roles: the role carries the meaning and the system chooses the look |
| Labels give way in order | When the bar is too narrow, plain actions lose their labels first, then back, then the primary action; the title is the last thing cut | Apple: decide which toolbar items give way as the bar narrows; keep the title concise |
| Text sizes | Button labels 16 pt, toolbar title 24 pt, kicker 12 pt; mission rows 15 pt over 12 pt | Microsoft's 10-foot guidance: 15 px minimum for main text, 12 px for supplemental text, on a 960 x 540 layout |
| Side margins | Content keeps 5% of the width clear at each side, 48 pt on a 960 pt screen, more when the safe area asks | Microsoft: keep essential interface 48 px from the sides of a 960 x 540 layout; draw only backgrounds to the edge |
| The bar reaches the edge | The toolbar's plate and rule span the screen; its controls stay inside the safe area | Microsoft: extend bars and backgrounds to the screen edges, keep interactive elements inside the safe area |
| Press and disabled states | Toolbar buttons show a pressed state, and a control that cannot be chosen draws at 35% | Apple: always include a press state for a custom button |

The unit checks (`CheckScreenTrees` in `Tools/UnitChecks.m`) hold the toolbar's
and the menu's numbers: the hit sizes, the text sizes, the order in which labels
give way, and the frames the solver produces for a 960 x 540 screen and for a
phone with a safe area.

## Two skins, one layout

`ScreenSkinStyle` has two members. `neon` is Arcline's look carried to Kestrel
Frontier and Ember Reach: a filled, glowing main action, outlines tinted with
the ink, dark cards with a hairline edge. Crosswind 1944 uses `heritage`, with the same
shapes with squarer corners, no glow, and a keyline inside the filled button,
as a painted plate would have. A game chooses a style and an accent colour and
nothing else; the layout, the sizes and the behaviour are common to both.

## Where the code differs from the references

- Apple prefers a toolbar's back control to be the symbol alone. The flight
  games name the destination instead ("Main Menu", "Missions"), because back
  leads to different places from different screens, and the label is the first
  to go when the bar is narrow.
- Apple advises against titling a view with the app's name. Arcline's home
  screen keeps its wordmark in the toolbar; the flight games' menu has no
  toolbar title and shows the unit as a kicker, with the wordmark in the body.
- Microsoft's 32 px minimum control height is for a pointer or a gamepad.
  The larger 44 pt touch minimum is used everywhere, so one layout serves
  touch and controller.

## Sources

- Apple, *Human Interface Guidelines*: Buttons.
  https://developer.apple.com/design/human-interface-guidelines/buttons
- Apple, *Human Interface Guidelines*: Toolbars.
  https://developer.apple.com/design/human-interface-guidelines/toolbars
- Microsoft, *Designing for Xbox and TV* (the 10-foot experience: scale,
  control and text sizes, the TV-safe area).
  https://learn.microsoft.com/en-us/previous-versions/windows/uwp/xbox-apps/designing-for-tv
- Microsoft, *UniformGrid Class* (Windows Presentation Foundation).
  https://learn.microsoft.com/en-us/dotnet/api/system.windows.controls.primitives.uniformgrid
