# Shot — design notes

Shot's chrome follows a Raycast-derived system: a quiet, near-black canvas where the screenshot is the only bright thing, with hairline borders instead of shadows-as-chrome and one white primary action.

## Tokens

| Role | Value |
|---|---|
| Canvas | `#07080a` |
| Surface | `#0d0d0d` |
| Surface elevated | `#101111` |
| Surface card (selected) | `#121212` |
| Hairline | `#242728` |
| Hairline strong | `rgba(255,255,255,0.16)` |
| Ink / body / mute | `#f4f4f6` / `#cdcdcd` / `#9c9c9d` |
| Selection accent | `#57c1ff` |

Annotation palette: red `#ff6161`, yellow `#ffc533`, green `#59d499`, blue `#57c1ff`, white, ink `#18191a`.

## Rules

- Dark only. The editor window always uses the dark appearance so annotations read the same everywhere.
- Radii: 7 px buttons, 12 px floating toolbar, 4 px keycaps.
- One white primary action per view (**Copy**). Everything else is monochrome.
- Depth comes from the surface ladder and hairlines. Shadows are reserved for floating elements and the screenshot itself.
- Type is the system font (SF Pro), 12–13 px in chrome, medium weight.
- Motion is short springs (about 0.3 s, damping 0.82). Nothing blocks input while it plays.
- Every control has a tooltip with its shortcut.

## Glass layer

The editor's floating chrome (toolbar, toast, popovers) is frosted glass over the dark canvas rather than a flat surface.

- **Material:** `NSVisualEffectView` (`hudWindow`, blending within the window) plus a faint top sheen and a cool-blue tint toward the trailing edge.
- **Edge:** a 1 px gradient hairline, bright white at the top-left, fading to transparent, ending in the `#57c1ff` accent at the bottom-right. A second inner highlight sits on the top lip.
- **Light:** the canvas carries a very faint blue-to-violet glow behind the toolbar so the glass has something to refract. The screenshot stays the brightest thing.
- **One row:** a single bar holds every tool. Colour, size, arrow heads and fill live in a popover from the colour chip; Beautify has its own popover.
- **Primary action:** Copy stays the one solid white control, with a soft accent glow.
