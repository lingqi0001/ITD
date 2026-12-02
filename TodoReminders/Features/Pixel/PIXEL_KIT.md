# Pixel kit (iOS) - API reference

Port of the Android pixel skin (AppSkin.kt, TimerPixelChrome.kt, PixelNav.kt, CalendarPixel.kt, CountdownPixel.kt).
All files live in `Features/Pixel/`. Everything is names-prefixed `Pixel`. One "cell" = one fat pixel; default 2 pt, snapped to whole device pixels.

## 1. Skin state (AppSkin.swift)

- `enum AppSkin { liquid, pixel }` - raw values `"Liquid" "Pixel"` (same as Android). iOS has no Frosted skin; `AppSkin(stored:)` maps a stored or backed-up `"Frosted"` to Liquid. `.en`, `.zh`, `.title(chinese:)`.
- `@Observable AppSkinController` - `current`, `select(_:)`, `selectForDial(_ TimerDialStyle)`, `reload()` (call after a backup restore).
  Persisted in UserDefaults `todo_skin.skin` / `todo_skin.last_glass`. Same rules as Android: pixel dial -> Pixel, other dial while Pixel -> last glass skin.
  Default with nothing stored: Pixel if saved `timer.style` is a pixel dial, else Liquid.
- `TimerDialStyle.isPixel` - pixelAlarm / pixelSport / pixelToilet.
- Environment: `@Environment(\.appSkin) var skin` (value, re-renders on change), `@Environment(\.isPixel)`, `@Environment(\.appSkinController)` (optional, to change skin), `@Environment(\.pixelPalette)` (TimerPalette from `timer.palette`).
- Already injected at the root by `.pixelSkinRoot(controller)` (TodoRemindersApp). Do not inject again.
- Skin picker: `SkinWelcomeView(initial:onContinue:)` (first launch cover + Settings > Appearance row `SkinSettingsRow()`).

```swift
struct Row: View {
    @Environment(\.isPixel) private var isPixel
    var body: some View { if isPixel { PixelText("Hello") } else { Text("Hello") } }
}
```

## 2. Colours and metrics (PixelColors.swift)

- `PixelColors` - `accent accentHi accentShade onAccent panel panelHi panelShade track outline shadow ink inkDim` (light/dark aware, from palette).
- `@PixelTheme private var px` - property wrapper giving the current `PixelColors` (reads `\.pixelPalette` + colour scheme). Use inside any View/ViewModifier.
- `@PixelCell(2) private var u` - cell size in pt snapped to device pixels (Android `cellPx`). `PixelMetrics.cell(_:scale:)`, `PixelMetrics.uiScale(sizeClass)` (Android `timerUiScale`).
- `PixelThemeReader { px in ... }` - closure form of `@PixelTheme`.
- `Color.pixelHi / .pixelShade / .pixelOn` - bevel highlight, bevel shade, readable ink for any fill.
- `\.pixelForeground` - ambient ink: pixel buttons set it so `PixelText/PixelIcon/PixelSymbol` with no colour follow the button.

## 3. Shapes, panels, rules (PixelShapes.swift)

- `PixelNotchedRect(cell:steps:)` - Shape, stepped/notched corners. `.pixelClip(cell:steps:)`.
- `GraphicsContext` helpers for Canvas code: `pixelCells(u,x0:y0:x:y:w:h:color:)`, `drawPixelPanel(u:x0:y0:w:h:fill:hi:shade:outline:)`, `drawPixelNotchedRect`, `drawPixelShadow`.
- `PixelPanelBackground(style: .raised/.sunken/.accent, fill:, shadow:)` and modifiers:
  - `.pixelPanel(.raised, fill:, shadow:)` - bevelled panel behind any view (reserves a bottom row for the hard shadow).
  - `.pixelCard()` - padded raised card (Android grouped card).
  - `.pixelChip(fill:bar:)` - flat notched chip, optional left bar.
  - `.pixelBorder(color, cell:)`, `.pixelShadow(color, opacity:, cells:)`, `.pixelPageBackground()` (track colour page).
- `PixelDottedRule(color:)`, `PixelDottedColumnRule(color:)` - dotted separators.
- `PixelBloom(left:right:strength:block:)` - stepped colour bloom page background.

```swift
VStack { ... }.pixelCard()
Text("Tag").padding(8).pixelChip(fill: px.panelShade, bar: .orange)
```

## 4. Text, symbols, digits, icons (PixelText.swift)

- `PixelText("Title", color:, rows: 12, cell: 2)` - bitmap font (English rasterised, scaled nearest-neighbour). CJK text falls back to smooth text of the same size.
- `PixelTextFit(...)` - fills width, ends with "…". `PixelChromeText(...)` - bitmap in English, smooth in zh locale (use for nav/notices).
- `PixelSymbol("calendar", color:, rows: 9, cell: 2)` - SF Symbol rasterised onto the grid.
- `PixelDigits("12:30", color:, cell: 2)` - fixed-width 5x7 digits. `pixelDigitsUnits(_)`, `PixelDigitGlyphs`.
- `PixelIcon(grid: PixelIconGrids.play, color:, cell:)` - character-grid icon. `PixelIconGrids`: play pause stop reset trash info pencil pin eye eyeSlash forwardEnd backwardEnd palette plus check enterFullscreen exitFullscreen, `grid(forSymbol:)`.
- `PixelRaster` - the low-level rasteriser (`textImage`, `symbolImage`, `widthCells`).

## 5. Controls (PixelControls.swift)

- `.buttonStyle(.pixel)` / `.pixelPanel` / `PixelButtonStyle(tone: .accent | .panel | .color(c), padded:)` - raised button, drops 1 cell when pressed, disabled = 50%.
- `PixelButton("Start", systemImage: "play.fill", tone:) { }`, `PixelIconButton(systemImage:/grid:, tone:, size:, label:) { }`, `PixelAddButton(tint:iconTint:label:) { }`.
- `.toggleStyle(.pixel)`, `PixelSwitch(isOn:)`.
- `PixelChip("Today", isSelected:) { }`.
- `PixelSegmentedControl([PixelSegment("a","Day"), ...], selection: $sel, height: 40)` - sunken track, hopping accent block (Android mode switch / TodoTabBar).
- `PixelSelectionBackdrop(pos:count:showsBlock:sunken:)` - animatable panel + block (animate `pos` with `.animation`).
- `PixelCheckBox(isOn:ring:fill:dotted:cell:)`, `PixelSectionHeader("Lists")`.

```swift
Button { } label: { HStack { PixelIcon(grid: PixelIconGrids.play); PixelText("Start") } }.buttonStyle(.pixel)
Toggle("Sound", isOn: $on).toggleStyle(.pixel)
```

## 6. Navigation (PixelNav.swift)

- `PixelNavBar(items: [PixelNavItem(id:title:symbol:)], selection: id?, height: 60) { id in ... }` - raised bar, selection hops cell by cell.
- `PixelTabNavigation(tabs:selected:moreExpanded:onSelect:onEdit:)` - app-shell version with the "More" row; used by `RootTabView` when `appSkin == .pixel`.

## Already wired

RootTabView (system tab bar hidden, pixel nav shown on all size classes when Pixel), floating "+" (`PixelAddButton`), TimerSkinSheet dial picker (`selectForDial`), Settings > Appearance > Skin, first-launch welcome.

## Not ported / notes

- Pixel page backgrounds, lists, calendar, countdown, interval list and timer chrome are for later phases; use the primitives above.
- `PixelTextWrap` (multi-line bitmap text) not ported; use smooth `Text` or `PixelTextFit`. Android glass-control skins (`GlassPixelSkin`, `GlasmioPixelMenuStyle`) have no iOS equivalent yet.
- Compact "calendar collapse" nav variant is Android-only (iOS has the More row instead).
