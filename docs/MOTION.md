# KatGaya motion guidelines

Every screen and element in KatGaya animates the same way. All timings and
curves live in `lib/ui/motion.dart`; never hard-code a `Duration` or `Curve`
anywhere else. **Every new element must follow these rules.**

## Timing (`Motion`)
| Token | Value | Use for |
|---|---|---|
| `Motion.fast` | 150 ms | Small state changes: PIN dot fill, chip select, icon swap, error text |
| `Motion.medium` | 300 ms | Most things: screen changes, cards appearing, tab slide, FAB swap |
| `Motion.slow` | 600 ms | Big reveals: splash, money counting up, progress bars filling |
| `Motion.stagger` | 45 ms | Gap between items appearing one after another (max 8 steps) |

## Curves
- `Motion.enter` (ease-out cubic): something **arrives**.
- `Motion.exit` (ease-in cubic): something **leaves**.
- `Motion.move` (ease-in-out cubic): something **moves or resizes** on screen.
- `Curves.easeOutBack`: only for small playful "pops" (logo, filled PIN dot).

## Building blocks
| Need | Use |
|---|---|
| Open a new screen | Plain `MaterialPageRoute`. The theme applies `KatPageTransitionsBuilder` (fade + slight rise in; page underneath recedes). |
| Element appears | `FadeSlideIn(index: n, child: …)`: fades in while rising 16 px. Give list items their position as `index` to stagger them, and a `ValueKey(id)` so only new items animate. |
| Swap one widget for another | `AnimatedSwitcher(transitionBuilder: fadeScaleTransition, …)` with a `ValueKey` on the child. |
| Show money | `AnimatedMoney(paise)`: counts up on first show, glides on change. |
| Section appears/disappears in a form | Wrap it in `AnimatedSize(curve: Motion.move)`. |
| Progress / ratio bars | `TweenAnimationBuilder` from 0 to the value with `Motion.slow`. |
| Wrong input | Shake + `HapticFeedback.heavyImpact()` (see `PinPad`). |

## Screens and taps
- **Top bar:** every screen with a top bar and scrolling content uses
  `HidingAppBarScaffold` (`lib/ui/widgets/hiding_scaffold.dart`). The bar
  slides away while scrolling down and slides back, animated, on the first
  upward scroll. It only hides when the content is long enough to scroll;
  short screens keep a fixed bar.
- **Search:** only the Home tab's top bar has `SearchButton`
  (`lib/ui/search/search_screen.dart`). New screens, settings and features
  must be added to `appPlaces()` so search can find them.
- **No tap ripples.** The theme turns off ink splashes and highlights
  (`NoSplash`). Do not add `InkRipple`/`InkSparkle` or splash colors back.

## Buttons
- Every button (filled, text, outlined, FAB, segmented, chips) has the same
  slightly rounded corners (`Shapes.buttonRadius` = 10 in `lib/ui/style.dart`),
  set once in the theme. Never pill-shaped; never set a shape per button.

## Rules
1. **Respect "Remove animations".** Use `Motion.of(context, d)` for durations
   and check `Motion.reduced(context)`. All building blocks above already do.
2. **Motion explains, never decorates.** Animate arrival, change and feedback;
   do not loop animations or animate things the user didn't cause (except the
   splash).
3. **Stay quick.** Nothing that blocks input runs longer than `Motion.medium`.
4. **Stagger lightly.** At most ~8 staggered items; later ones appear together.
5. **Haptics pair with feedback:** `selectionClick` for key taps,
   `heavyImpact` for errors.

## Forms and Save

- Every form saves with `SaveAction` (theme green `creditColor`, contrasting ✓) at the top right of
  its app bar, after the delete icon. No Save buttons at the bottom of a
  form: users had to scroll to find them.
- Form screens use `HidingAppBarScaffold(pinned: true, ...)` so the bar,
  and Save, never hide while scrolling.
- Review: swipe right accepts, left rejects (`ResistantSwipe`: stiff first
  32 px, commits past 45% of the width, springs back otherwise). Cards show a
  green left edge and red right edge as the hint; tap edits.
- Colours: only theme colours (`colorScheme`, `creditColor`, `debitColor`).
  Never introduce new hex colours.

## Pop-ups

- Dialogs and bottom sheets are 20% larger than Material's default: open
  them with `showKatDialog` / `showKatSheet` (`lib/ui/widgets/dialogs.dart`),
  never `showDialog` / `showModalBottomSheet` directly. Size, corners and
  padding come from `dialogTheme` in `app.dart`; title and text sizes are
  set smaller there so they read at 24 / 16 after the scale.

## Snackbars

A snackbar with an action (Undo) must set `persist: false` and a `duration` (4 s): Flutter otherwise keeps it until swiped away.
