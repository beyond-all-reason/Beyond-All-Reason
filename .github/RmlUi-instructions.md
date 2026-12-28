# RmlUi Instructions

Read this before adding or changing a widget under `luaui/RmlWidgets/`. The root `AGENTS.md` covers everything that
is not specific to RmlUi.

Start from these two widgets. Both are small, driven by their data model, and free of DOM calls:

- `luaui/RmlWidgets/gui_transport_settings/`: a panel with rows, buttons, toggles, and a collapse. It loads only in dev
  mode with the tractor beam modoption.
- `luaui/RmlWidgets/gui_mission_hint/`: a single box that a gadget fills, with translated text. It loads only in
  missions.

## The model is king (read this first)

**To change the view, change the data model, never the DOM.** You assign fields on the model handle, and data binding
(`{{}}`, `data-if`, `data-visible`, `data-for`, `data-attr-*`, `data-class-*`, `data-event-*`) updates the elements.

Do not write JS/jQuery-style DOM code (`GetElementById`, `QuerySelector(All)`, `:SetClass`, `:SetAttribute`,
`:SetProperty`, `.inner_rml`, `AppendChild`/`RemoveChild`/`InsertBefore`) to drive ordinary UI state. A widget that
reaches for these to show, hide, or update things is built wrong; rebuild it around the model.

### Behavior goes in the model too

Do not wire behavior through inline `onclick=` / `onkeyup=` / `onchange=` handlers that call `widget:SomeFunction()`.
They are a second, untracked control path beside the model. Put the function in the model table and call it with
`data-event-*`:

```rml
<button data-event-click="confirm()">OK</button>
<input data-event-keyup="onType()" />
```
```lua
local function onType(event)
	local element = event.current_element -- the element the handler is on
	filterBy(element and element:GetAttribute("value") or "")
end
```

The function receives the event first, then the arguments written in the RML: `step(row.key, -1)` calls
`step(event, key, direction)`. `data-event-*` has no `element` token. Use `event.current_element` for the element with
the handler; `event.target_element` is where the event started, which may be a child. `event.parameters` holds values
such as `value` and `button` (0 left, 1 right, 2 middle).

`widget:Initialize`, `widget:Shutdown`, and other callins stay `widget:` methods. They are the engine's API, not UI
handlers.

### The escape hatch

Direct DOM access is allowed only in these cases:

1. **A confirmed RmlUi binding bug.** Name the upstream issue, or the steps that show it.
2. **Element geometry.** Dragging a panel, following the mouse, and reading an element's position have no binding.
3. **A measured hot path** where data binding is proven too slow.

Every such call carries a marker on its line or the line above, with a technical reason that matches a case:

```lua
-- rml-dom-escape: dragging needs the panel's live position
local panel = document:GetElementById("my-panel")
```

No marker, no DOM call. "It was easier" is not a reason.

Older widgets break these rules: `gui_terraform_brush` builds lists through `inner_rml`, and `gui_map_labels`,
`gui_weather_brush`, `gui_feature_placer`, `gui_diffuse_library`, and `gui_decal_placer` use inline handlers. That is
debt, not a pattern to copy.

## Files and Loading

Each widget has its own folder, and its files share the folder's name:

```
luaui/RmlWidgets/gui_my_panel/
    gui_my_panel.lua     # logic, data model, event functions
    gui_my_panel.rml     # markup
    gui_my_panel.rcss    # styles
```

A module (`modules/README.md`) keeps its RmlUi widgets in `modules/<module>/rml_widgets/` instead.

| File | Purpose |
| --- | --- |
| `luaui/rml_setup.lua` | Creates the `shared` context, loads the fonts (Exo 2, Poppins), sets cursor aliases |
| `luaui/RmlWidgets/rml_context_manager.lua` | Sets every context's `dp_ratio` from the resolution and the `ui_scale` setting |
| `luaui/RmlWidgets/terraform_shared/*.rcss` | Element defaults, utility classes, and a color palette (see Styling) |

Use the `shared` context. Model names must be unique in it. Never set `dp_ratio` on it from a widget, because that
rescales every other RmlUi widget.

## Lua Pattern

```lua
local widget = widget ---@type Widget

function widget:GetInfo()
	-- as in any widget
end

local MODEL_NAME = "my_panel"
local RML_PATH = "luaui/RmlWidgets/gui_my_panel/gui_my_panel.rml"

local context, document, dm

local function toggleOpen()
	dm.open = not dm.open
end

function widget:Initialize()
	context = RmlUi.GetContext("shared")
	if not context then
		widgetHandler:RemoveWidget()
		return
	end
	dm = context:OpenDataModel(MODEL_NAME, {
		title = BAR.I18N("ui.myPanel.title"),
		open = true,
		rows = buildRows(),
		toggleOpen = toggleOpen,
	}, self)
	document = dm and context:LoadDocument(RML_PATH, self)
	if not document then
		widgetHandler:RemoveWidget()
		return
	end
	document:Show()
end

function widget:Shutdown()
	if document then
		document:Close()
		document = nil
	end
	if dm then
		context:RemoveDataModel(MODEL_NAME)
		dm = nil
	end
end
```

- Build the model table in `Initialize`, so a restarted widget never starts from old state.
- Text comes from `BAR.I18N` in Lua and reaches the RML through the model. Refresh it in `widget:LanguageChanged()`.
- Do not poll game state every frame. Update from callins, or check on an interval and assign only what changed.
- A panel that stays up during a game hides while the lobby is open: `widget:RecvLuaMsg` receives
  `LobbyOverlayActive1` when it opens and `LobbyOverlayActive0` when it closes.

### Model rules

- Every root key must exist when the model opens. Assigning a new root key later is an error, and so is replacing a
  function. Start an empty field as `""` or `false`; a `nil` field does not exist.
- `dm.field = value` refreshes the elements bound to it. An unchanged string, number, or boolean does nothing; a table
  always refreshes.
- `dm.rows[3].label = "x"` works, and refreshes everything bound to `rows`. To change many entries, edit your own Lua
  table and then assign it once: `dm.rows = rows`. `dm:__SetDirty("rows")` refreshes without assigning.
- Reading a table field returns a proxy, not your table: `#dm.rows` and `ipairs(dm.rows)` do not see its entries. Keep
  your own reference to the table and loop over that.

## RML Document

```rml
<rml>
<head>
	<link type="text/rcss" href="../terraform_shared/styles.rcss" />
	<link type="text/rcss" href="gui_my_panel.rcss" />
</head>
<body data-model="my_panel">
	<div class="mp-panel">
		<div class="mp-title" data-event-click="toggleOpen()">{{title}}</div>
		<div data-if="open">
			<div class="mp-row" data-for="row : rows">{{row.label}}</div>
		</div>
	</div>
</body>
</rml>
```

- Shared stylesheets come first and the widget's own last. All bound content sits inside the `data-model` element.
- The body does not fill the screen, and has no size at all when its panel is positioned absolutely. Position the
  panel with `dp`, `vh`, or `vw`: a percentage such as `top: 34%` comes out as 0. For layouts such as centering, add a
  full-screen root (`width: 100vw; height: 100vh`).
- RmlUi takes the mouse wherever one of its elements is under the cursor, so the game and `widget:MousePress` never see
  those clicks. Put `pointer-events: none` on a full-screen root and `pointer-events: auto` on the panel inside it.
- SVG goes through the model too: `<svg data-attr-src="icon" />` takes a file path or the SVG text itself, so build the
  text in Lua and assign it.

## Data Binding

| Syntax | Purpose | Example |
| --- | --- | --- |
| `{{var}}` | Text interpolation | `<span>{{playerName}}</span>` |
| `data-if="expr"` | Conditional display (removes from layout) | `<div data-if="expanded">...</div>` |
| `data-visible="expr"` | Conditional visibility (keeps layout space) | `<div data-visible="showStar">...</div>` |
| `data-for="item : array"` | Array iteration | `<div data-for="tab : tabs">{{tab.label}}</div>` |
| `data-class-name="bool"` | Toggle one class | `data-class-loading="isLoading"` |
| `data-attr-name="expr"` | Set an attribute | `data-attr-class="'tab ' + (active ? 'on' : 'off')"` |
| `data-attrif-name="bool"` | Set an attribute when true, remove it when false | `<button data-attrif-disabled="!canSubmit">` |
| `data-style-prop="expr"` | Dynamic RCSS property | `data-style-width="progress + '%'"` |
| `data-rml="expr"` | Set inner RML (can inject markup) | `<div data-rml="statusHtml"></div>` |
| `data-value="var"` | Two-way input binding (no expressions) | `<input data-value="playerName" />` |
| `data-checked="var"` | Two-way checkbox/radio binding | `<input type="checkbox" data-checked="enabled" />` |
| `data-event-click="fn()"` | Call a model function on any event | `data-event-mousedown="setTab(tab.id)"` |

### Expression syntax

Expressions use a small language of their own, **not Lua**:

- String literals use single quotes: `'hello'`. Double quotes delimit the RML attribute.
- `+` concatenates when either operand is a string: `'Player ' + name`.
- A boolean prints as `1` or `0`: write `{{on ? 'yes' : 'no'}}`.
- Operators, tightest first: `!`, `* /`, `+ -`, `== != < <= > >=`. After those, `&&`, `||`, `|` (pipe), and `? :` share
  one level and run left to right, so `a || b && c` means `(a || b) && c`. Use parentheses when you mix them.
- Pipes transform a value and can be chained: `i * 3.14 | round | format(2)`. Built in: `to_upper`, `to_lower`,
  `round`, `format(precision, removeTrailingZeros?)`.

### Gotchas

- **`data-if` needs a visible `display`.** If the stylesheet sets `display: none`, the element stays hidden whatever
  the expression says.
- **`data-value` updates its field after the `change` event runs** (RmlUi issue #668, open), so a model function that
  reads the field gets the old value. Read `event.parameters.value` instead. `data-checked` updates its field first, so
  read the field there.
- **`data-if` hides an element; it does not create one.** Animations inside it start when the document loads, not when
  it shows.
- **`data-value` and `data-checked` take no expressions.** Use `data-attr-value` with `data-event-change` instead.
- **Never touch the DOM inside a `data-for`.** The engine reuses the loop's elements; `AppendChild`, `RemoveChild`, or
  `inner_rml` in there is undefined behavior and can crash.
- **`data-*` attributes added to an existing element do nothing.** Bindings are set up when the element is created.
- **A model field hides a `data-for` iterator with the same name.** Give every iterator a name no root field uses.
- **`{{` in text always starts a binding.** Comments are skipped, so a commented-out one is safe.

## Styling

- **RmlUi has no default styles:** an unstyled `div` is inline, and text needs a `font-family`. Link
  `../terraform_shared/styles.rcss`, which gives common elements the font, display, and size you expect, or set them
  yourself.
- There is no shared theme for game widgets. Give a widget its own `.rcss`, with a short prefix on every class name
  (`ts-`, `mh-`), and keep its colors there rather than in Lua or inline styles.
- The terraform tools also link `rml-utility-classes.rcss` (Tailwind-like: `flex`, `p-3`, `text-sm`, `hidden`) and
  `palette-standard-global.rcss` (`text-warning`, `bg-darkest`, `border-dark`). In a widget that links them, use those
  classes instead of writing the same rule or color again.
- `.border-0` in the utility classes is a transparent 1dp border, not no border. On an element that fills a tight slot
  it adds 2dp; set `box-sizing: border-box` there.

### Units

- **`dp`** scales with the resolution and the player's UI scale. Use it for sizes and spacing.
- **`vh`/`vw`** are relative to the screen. Use them for screen-aware positioning.
- **`rem`** is relative to the base font size. Use it for text.

### RCSS differs from CSS

RCSS is CSS2 with selected CSS3 features. An unknown property logs a warning; an unsupported selector is ignored
without one. When a CSS feature does nothing, check here:

- **`rgba()` alpha is 0-255**, not 0-1: `rgba(255, 0, 0, 128)` is half-transparent red. `#rrggbbaa` also works.
- **Borders are always solid.** `border: 1dp <color>` is the only form; there is no `border-style`.
- **No `background-image`.** Use a decorator: `decorator: image(...)`. `background` only sets the color.
- **`:focus` also applies to the parents** of the focused element, as `:hover` and `:active` do.
- **`opacity` is inherited.**
- **There are no pseudo-elements:** no `::before`, `::after`, or `::placeholder`.
- **Flex items have no `order`** and no `flex-basis: content`.
- **No nested `@media`** and no range syntax (`<=`, `>=`) in media queries.
- **`overflow: hidden` does not clip transformed children** unless the clipping ancestor also has `clip: always`. With
  it, an oversized rotated child makes a clean diagonal edge that keeps its angle at any size.

### Transitions

```rcss
.mp-button {
	transition: background-color 0.15s, transform 0.15s quadratic-out;
}
```

- Transitions run only when a **class or pseudo-class changes**. A change through `data-style-*` or a direct property
  does not trigger one, so toggle a class with `data-class-*` and define the transition for it.
- One `transition` line holds all of them, separated by commas; a second line replaces the first.
- Timing functions, each with `-in`, `-out`, and `-in-out`: `back`, `bounce`, `circular`, `cubic`, `elastic`,
  `exponential`, `linear`, `quadratic`, `quartic`, `quintic`, `sine`.
- `exponential`, `elastic`, and `bounce` jitter visibly on small moves of a few `dp`. Prefer `quadratic-out` or
  `cubic-out`.

### Keyframe animations

Use `@keyframes` for motion that starts when an element is created, such as rows appearing in a `data-for`. A new
element has no earlier state for a transition to start from.

```rcss
.mp-row { animation: 0.45s quadratic-out 1 slide-in; } /* duration, delay?, tween?, iterations?, name */
@keyframes slide-in {
	0%   { transform: translateX(-540dp); }
	100% { transform: translateX(0dp); }
}
```

- **Animate `translateX` in `dp`, not `%`.** A percentage is resolved against the element's size when the animation is
  set up, and a new element has no size yet: it fades but never moves.
- **`animation` is a shorthand only.** There are no `animation-delay` or `animation-name` properties.
- **There is no fill mode.** After the animation the element returns to its normal style, so that style must match the
  last keyframe. During a delay it shows its normal style, not the first keyframe, so a delayed entrance flashes.
- **Stagger rows with holds inside the keyframes**, not with a delay. Give each position its own keyframes through
  `:nth-child`, and let later rows use the plain version:

  ```rcss
  @keyframes slide-in-2 { 0%, 10% { transform: translateX(-540dp); } 54%, 100% { transform: translateX(0dp); } }
  .mp-list > div:nth-child(2) { animation: 0.45s quadratic-out 1 slide-in-2; }
  ```

## Performance

RmlUi layout runs on the main thread, inside the frame. Every element costs layout time, and showing, hiding, or
resizing one starts a new layout. Habits that are fine in a browser drop frames here.

### Prefer `display: block`

Block layout takes one pass. A content-sized flex column measures its children before it places them, so every nested
column doubles the layout time. For 40 rows of text on one machine:

| Nesting depth | 1 | 2 | 3 | 4 | 5 | 6 |
| --- | --- | --- | --- | --- | --- | --- |
| Flex columns | 0.26 ms | 0.50 ms | 0.98 ms | 1.95 ms | 3.82 ms | 7.66 ms |
| Blocks | 0.14 ms | 0.14 ms | 0.14 ms | 0.14 ms | 0.14 ms | 0.14 ms |

```rcss
/* BAD: a flex column only to stack things */
.mp-list { display: flex; flex-direction: column; gap: 3dp; }

/* GOOD */
.mp-list { display: block; }
.mp-list > div { margin-bottom: 3dp; }
```

Flex is justified in two cases:

1. A child has to fill the space that is left, with `flex: 1`, inside a container of fixed size.
2. A row splits into columns, with `flex-direction: row` and `display: block` children.

When you use it, write `flex: <number>` on the items so their content is not measured first, give the cross axis a
definite size, and never nest a flex column in another. See the
[upstream notes](https://mikke89.github.io/RmlUiDoc/pages/rcss/flexboxes.html#performance).

- **Give rows inside a flex column a fixed `height`.** It halved the times above. In block layout it saves nothing.
- **Make scroll containers block** with `overflow: hidden scroll`. A flex one measures all its content first.

### Keep the element count low

One shared element beats one per item. This applies to tooltips, detail panels, and previews, where only one shows at
a time:

```rml
<div data-for="item : items" class="mp-row" data-event-mouseover="setHovered(item.desc)">{{item.name}}</div>
<div data-if="hoveredDesc != ''">{{hoveredDesc}}</div>
```

- Use `data-if` for rarely needed parts, which removes them from layout, rather than hiding them with opacity.
- Avoid hover rules that change layout. Color and opacity changes are cheaper.

## Debugging

- `/luaui reload` restarts RmlUi and reloads every widget with its documents and styles. Restarting only your widget
  keeps the cached stylesheet; call `document:ReloadStyleSheet()` to read it again.
- `RmlUi.SetDebugContext("shared")` opens RmlUi's element inspector. Do not ship the call, or a reload or debug button.
- A BOM at the start of a `.rcss` file logs a warning and loses the first rule.
- To reload a document from one of its own event functions, set a flag and act on it in `widget:Update`. Closing it
  inside the event frees the model that is still in use.
