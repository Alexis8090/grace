//! Grace Native Cross-Platform UI Framework (`std.ui`).
//!
//! Zero-JS-VM, zero-GC, zero-external-toolchain native UI powered by Grace's compile-time
//! `ui { ... }` DSL, order-independent zero-parsing `Style` & `Color` builders, Flexbox + CSS Grid
//! layout, fine-grained reactive signals, frame-clock spring/easing animations, 2D Canvas, and
//! native WebView embedding:
//!
//! - **Linux:** GDK 4 / GTK 4 + GPU-accelerated GSK scene graph + Pango/Cairo + lazy WebKitGTK 6.0 (pure C `dlopen`)
//! - **macOS:** AppKit + QuartzCore (`CALayer`) + CoreGraphics/CoreText + `WKWebView` (pure C ObjC runtime `dlopen`)
//! - **Web (`--target web`):** WebAssembly (`wasm32-wasi` reactor, ~110 KB) + zero-dependency Browser DOM, HiDPI Canvas2D & `<iframe>` WebView IPC
//! - **Headless:** Deterministic layout, event simulation, animation stepping & JSON tree snapshots for `grace test`

use std.web.{UiNode}

/// Modifier key bitmask: Shift.
pub const MOD_SHIFT: i64 = 1
/// Modifier key bitmask: Control.
pub const MOD_CTRL: i64  = 2
/// Modifier key bitmask: Alt / Option.
pub const MOD_ALT: i64   = 4
/// Modifier key bitmask: Super / Command.
pub const MOD_META: i64  = 8

/// Zero-allocation packed RGBA color value (`Color.hex(0x6366f1)`, `Color.rgba(...)`, `Color.parse(...)`).
pub struct Color

impl Color {
    /// Creates an opaque sRGB color from a 24-bit hex integer (`0xRRGGBB`).
    pub fn hex(rgb: i64) -> Color
    /// Creates an sRGB color with alpha from a 32-bit hex integer (`0xRRGGBBAA`).
    pub fn hexa(rgba: i64) -> Color
    /// Creates an opaque sRGB color from channel values in `0..255`.
    pub fn rgb(r: i64, g: i64, b: i64) -> Color
    /// Creates an sRGB color from `r, g, b` (`0..255`) and alpha `a` (`0.0..1.0`).
    pub fn rgba(r: i64, g: i64, b: i64, a: f64) -> Color
    /// Parses an arbitrary CSS color string (`"#rgb"`, `"#rrggbb"`, `"#rrggbbaa"`, `"rgb(...)"`, `"rgba(...)"`).
    pub fn parse(s: str) -> Color
    /// Returns opaque white (`#ffffff`).
    pub fn white() -> Color
    /// Returns opaque black (`#000000`).
    pub fn black() -> Color
    /// Returns fully transparent black.
    pub fn transparent() -> Color
    /// Returns a copy of this color with alpha set to `a` (`0.0..1.0`).
    pub fn alpha(self, a: f64) -> Color
}

/// Order-independent, immutable, zero-parsing style value passed via `style:` on any `ui { ... }` element.
///
/// Unlike order-sensitive modifier chains, `p()`/`padding` is always inside the box and `m()`/`margin`
/// is always outside, while `bg`, `radius`, `border`, and `shadow` always composite in the correct
/// order regardless of method call sequence. Every builder method returns a new immutable `Style`.
pub struct Style

impl Style {
    /// Creates an empty style with no properties set.
    pub fn new() -> Style
    /// Returns a new style combining `self` with every explicitly set field from `other` (which wins).
    pub fn merge(self, other: Style) -> Style

    // --- Sizing ---

    /// Sets fixed logical width in pixels.
    pub fn w(self, px: f64) -> Style
    /// Sets fixed logical height in pixels.
    pub fn h(self, px: f64) -> Style
    /// Sets both fixed width and height in logical pixels.
    pub fn size(self, w: f64, h: f64) -> Style
    /// Sets width as a percentage (`0.0..100.0`) of parent available width.
    pub fn w_pct(self, pct: f64) -> Style
    /// Sets height as a percentage (`0.0..100.0`) of parent available height.
    pub fn h_pct(self, pct: f64) -> Style
    /// Sets width to `100%` of parent available width.
    pub fn w_full(self) -> Style
    /// Sets height to `100%` of parent available height.
    pub fn h_full(self) -> Style
    /// Sets both width and height to `100%` of parent available space.
    pub fn fill(self) -> Style
    /// Sets minimum logical width in pixels.
    pub fn min_w(self, px: f64) -> Style
    /// Sets maximum logical width in pixels.
    pub fn max_w(self, px: f64) -> Style
    /// Sets minimum logical height in pixels.
    pub fn min_h(self, px: f64) -> Style
    /// Sets maximum logical height in pixels.
    pub fn max_h(self, px: f64) -> Style

    // --- Inner Padding & Outer Margin (Order-Independent) ---

    /// Sets uniform inner padding on all four sides in pixels.
    pub fn p(self, px: f64) -> Style
    /// Sets horizontal (left & right) inner padding in pixels.
    pub fn px(self, px: f64) -> Style
    /// Sets vertical (top & bottom) inner padding in pixels.
    pub fn py(self, px: f64) -> Style
    /// Sets top inner padding in pixels.
    pub fn pt(self, px: f64) -> Style
    /// Sets right inner padding in pixels.
    pub fn pr(self, px: f64) -> Style
    /// Sets bottom inner padding in pixels.
    pub fn pb(self, px: f64) -> Style
    /// Sets left inner padding in pixels.
    pub fn pl(self, px: f64) -> Style
    /// Sets uniform outer margin on all four sides in pixels.
    pub fn m(self, px: f64) -> Style
    /// Sets horizontal (left & right) outer margin in pixels.
    pub fn mx(self, px: f64) -> Style
    /// Sets vertical (top & bottom) outer margin in pixels.
    pub fn my(self, px: f64) -> Style
    /// Sets top outer margin in pixels.
    pub fn mt(self, px: f64) -> Style
    /// Sets right outer margin in pixels.
    pub fn mr(self, px: f64) -> Style
    /// Sets bottom outer margin in pixels.
    pub fn mb(self, px: f64) -> Style
    /// Sets left outer margin in pixels.
    pub fn ml(self, px: f64) -> Style

    // --- Layout, Flexbox & Positioning (No Scope Restrictions) ---

    /// Sets spacing between children along both axes in pixels.
    pub fn gap(self, px: f64) -> Style
    /// Sets horizontal and vertical child spacing independently in pixels.
    pub fn gap_xy(self, gx: f64, gy: f64) -> Style
    /// Sets flex grow factor with `0` basis (`flex: grow 1 0px`).
    pub fn flex(self, grow: f64) -> Style
    /// Sets flex grow factor while keeping intrinsic basis.
    pub fn grow(self, v: f64) -> Style
    /// Sets flex shrink factor (`0.0` prevents shrinking).
    pub fn shrink(self, v: f64) -> Style
    /// Arranges children horizontally in a row.
    pub fn row(self) -> Style
    /// Arranges children vertically in a column.
    pub fn col(self) -> Style
    /// Enables multi-line flex wrapping.
    pub fn wrap(self) -> Style
    /// Sets main-axis distribution (`"start"`, `"center"`, `"end"`, `"between"`, `"around"`, `"evenly"`).
    pub fn justify(self, mode: str) -> Style
    /// Sets cross-axis alignment (`"stretch"`, `"start"`, `"center"`, `"end"`).
    pub fn items(self, mode: str) -> Style
    /// Overrides parent cross-axis alignment for this element (`"auto"`, `"stretch"`, `"start"`, `"center"`, `"end"`).
    pub fn align_self(self, mode: str) -> Style
    /// Centers children on both main and cross axes.
    pub fn center(self) -> Style
    /// Positions this element absolutely relative to its parent bounds.
    pub fn absolute(self) -> Style
    /// Positions this element in normal flow (default).
    pub fn relative(self) -> Style
    /// Sets top offset in pixels for absolute positioning.
    pub fn top(self, px: f64) -> Style
    /// Sets right offset in pixels for absolute positioning.
    pub fn right(self, px: f64) -> Style
    /// Sets bottom offset in pixels for absolute positioning.
    pub fn bottom(self, px: f64) -> Style
    /// Sets left offset in pixels for absolute positioning.
    pub fn left(self, px: f64) -> Style
    /// Sets all four offsets (`top`, `right`, `bottom`, `left`) in pixels.
    pub fn inset(self, px: f64) -> Style
    /// Sets stacking order (`z_index > 0` composites cleanly above native WebViews).
    pub fn z_index(self, z: i64) -> Style
    /// Hides or shows this element (`display: none` when `true`).
    pub fn hidden(self, v: bool) -> Style
    /// Clips child content to this element's rounded bounds.
    pub fn overflow_hidden(self) -> Style
    /// Enables vertical scrolling with native overlay scrollbar.
    pub fn overflow_scroll(self) -> Style
    /// Shows pointing-hand cursor on hover.
    pub fn cursor_pointer(self) -> Style
    /// Ignores pointer hit-testing on this element.
    pub fn pointer_none(self) -> Style

    // --- Visuals, Borders, Gradients & Shadows ---

    /// Sets solid background fill color.
    pub fn bg(self, c: Color) -> Style
    /// Sets a linear gradient fill (`angle_deg` clockwise from top: `90` right, `135` bottom-right, `180` down).
    pub fn bg_gradient(self, angle_deg: f64, from: Color, to: Color) -> Style
    /// Sets foreground text / accent color (inherited by descendant `Text` nodes).
    pub fn color(self, c: Color) -> Style
    /// Sets corner radius in logical pixels.
    pub fn radius(self, px: f64) -> Style
    /// Sets full pill / circular corner radius (`min(w, h) / 2`).
    pub fn radius_full(self) -> Style
    /// Sets uniform border width and color on all four sides.
    pub fn border(self, width: f64, c: Color) -> Style
    /// Sets top border width and color.
    pub fn border_t(self, width: f64, c: Color) -> Style
    /// Sets right border width and color.
    pub fn border_r(self, width: f64, c: Color) -> Style
    /// Sets bottom border width and color.
    pub fn border_b(self, width: f64, c: Color) -> Style
    /// Sets left border width and color.
    pub fn border_l(self, width: f64, c: Color) -> Style
    /// Updates border color without changing border widths.
    pub fn border_color(self, c: Color) -> Style
    /// Sets a custom outset drop shadow (`x`, `y`, `blur`, `color`).
    pub fn shadow(self, x: f64, y: f64, blur: f64, c: Color) -> Style
    /// Applies a subtle small elevation drop shadow.
    pub fn shadow_sm(self) -> Style
    /// Applies a medium card drop shadow.
    pub fn shadow_md(self) -> Style
    /// Applies a pronounced elevated drop shadow.
    pub fn shadow_lg(self) -> Style
    /// Removes any drop shadow.
    pub fn shadow_none(self) -> Style

    // --- Typography ---

    /// Sets font size in logical pixels.
    pub fn font_size(self, px: f64) -> Style
    /// Sets numeric font weight (`100..900`, e.g. `400`, `500`, `600`, `700`).
    pub fn font_weight(self, w: i64) -> Style
    /// Shorthand for `font_weight(700)`.
    pub fn bold(self) -> Style
    /// Shorthand for `font_weight(600)`.
    pub fn semibold(self) -> Style
    /// Shorthand for `font_weight(500)`.
    pub fn medium(self) -> Style
    /// Selects the platform monospace font family.
    pub fn mono(self) -> Style
    /// Selects the platform sans-serif UI font family.
    pub fn sans(self) -> Style
    /// Sets horizontal text alignment (`"left"`, `"center"`, `"right"`).
    pub fn text_align(self, align: str) -> Style
    /// Truncates single-line text with an ellipsis when exceeding width.
    pub fn truncate(self) -> Style

    // --- Transforms & Motion ---

    /// Sets layer opacity (`0.0..1.0`).
    pub fn opacity(self, a: f64) -> Style
    /// Sets uniform scale transform around element center.
    pub fn scale(self, v: f64) -> Style
    /// Sets 2D translation offset in pixels.
    pub fn translate(self, x: f64, y: f64) -> Style
    /// Sets clockwise rotation around element center in degrees.
    pub fn rotate(self, deg: f64) -> Style
    /// Enables cubic ease-out property transitions with duration `ms`.
    pub fn transition(self, ms: f64) -> Style
    /// Enables spring-physics property transitions with `stiffness` and `damping`.
    pub fn spring(self, stiffness: f64, damping: f64) -> Style

    // --- Built-in State & Theme Overrides ---

    /// Applies `st` when the pointer hovers over this element.
    pub fn hover(self, st: Style) -> Style
    /// Applies `st` while this element is actively pressed.
    pub fn active(self, st: Style) -> Style
    /// Applies `st` while this element holds keyboard focus.
    pub fn focus(self, st: Style) -> Style
    /// Applies `st` when dark mode is active.
    pub fn dark(self, st: Style) -> Style
    /// Applies `st` when light mode is active.
    pub fn light(self, st: Style) -> Style
}

/// Native cross-platform desktop application runtime (`App.new(name)`).
pub struct App

impl App {
    /// Creates a new native UI application instance.
    pub fn new(name: str) -> App
    /// Creates and registers a native window owned by this application.
    pub fn window(mut self, title: str, width: i64, height: i64) -> Window
    /// Sets application color theme (`"system"`, `"dark"`, or `"light"`).
    pub fn set_theme(mut self, mode: str)
    /// Returns `true` if dark mode is currently active (live OS appearance when `"system"`).
    pub fn is_dark(self) -> bool
    /// Reads UTF-8 text from the OS clipboard (`GdkClipboard` / `NSPasteboard`).
    pub fn clipboard_get(self) -> str
    /// Writes UTF-8 text to the OS clipboard.
    pub fn clipboard_set(mut self, text: str)
    /// Opens `url` in the system's default web browser.
    pub fn open_url(self, url: str) -> bool
    /// Returns the active platform backend (`"gtk4"`, `"appkit"`, `"web"`, or `"headless"`).
    pub fn backend(self) -> str
    /// Returns `true` if the native WebView engine (`WebKitGTK 6.0` / `WKWebView`) is available.
    pub fn is_webview_available(self) -> bool
    /// Schedules a repeating main-thread timer firing every `ms` milliseconds. Returns timer ID.
    pub fn on_interval(mut self, ms: i64, cb: fn()) -> i64
    /// Schedules a one-shot main-thread timer firing after `ms` milliseconds. Returns timer ID.
    pub fn after(mut self, ms: i64, cb: fn()) -> i64
    /// Cancels an active timer by ID.
    pub fn cancel_timer(mut self, id: i64)
    /// Runs the native OS GUI event loop until all windows close or `quit()` is called.
    pub fn run(mut self) -> i64
    /// Runs `frames` deterministic headless frames of `dt_ms` milliseconds each (ideal for tests).
    pub fn run_frames(mut self, frames: i64, dt_ms: i64) -> i64
    /// Exits the application event loop cleanly.
    pub fn quit(mut self)
}

/// Native top-level window hosting a Grace reactive `ui { ... }` view tree.
pub struct Window

impl Window {
    /// Updates the window title bar text.
    pub fn set_title(mut self, title: str)
    /// Resizes the window client area to `width x height` logical pixels.
    pub fn set_size(mut self, width: i64, height: i64)
    /// Sets minimum logical window dimensions.
    pub fn min_size(mut self, width: i64, height: i64)
    /// Sets maximum logical window dimensions.
    pub fn max_size(mut self, width: i64, height: i64)
    /// Enables or disables user window resizing.
    pub fn set_resizable(mut self, resizable: bool)
    /// Enables or disables OS window decorations.
    pub fn set_decorated(mut self, decorated: bool)
    /// Sets titlebar style (`"default"`, `"unified"`, or `"hidden"`).
    pub fn set_titlebar_style(mut self, style: str)
    /// Returns current logical window width.
    pub fn width(self) -> i64
    /// Returns current logical window height.
    pub fn height(self) -> i64
    /// Returns display HiDPI backing scale factor (e.g. `1.0`, `1.5`, `2.0`).
    pub fn scale(self) -> f64
    /// Returns `true` if dark mode is active for this window.
    pub fn is_dark(self) -> bool
    /// Overrides this window's color theme (`"system"`, `"dark"`, or `"light"`).
    pub fn set_theme(mut self, mode: str)
    /// Binds the reactive root view builder (`|| { ui { ... } }`).
    /// Every `Signal` / `StrSignal` read inside `builder` automatically triggers batched updates.
    pub fn render(mut self, builder: fn() -> UiNode)
    /// Manually marks the window dirty for re-render and repaint on the next frame.
    pub fn invalidate(mut self)
    /// Moves keyboard focus to the element with matching `#id`.
    pub fn set_focus(mut self, id: str)
    /// Programmatically scrolls the `ScrollView` with matching `#id` to `(x, y)`.
    pub fn scroll_to(mut self, id: str, x: f64, y: f64)
    /// Navigates the embedded `<WebView#id>` to `url`.
    pub fn webview_load_url(mut self, id: str, url: str)
    /// Loads inline HTML string into the embedded `<WebView#id>` with `base_url`.
    pub fn webview_load_html(mut self, id: str, html: str, base_url: str)
    /// Evaluates JavaScript inside the embedded `<WebView#id>`.
    pub fn webview_eval_js(mut self, id: str, js: str)
    /// Navigates the embedded `<WebView#id>` back in history.
    pub fn webview_go_back(mut self, id: str)
    /// Navigates the embedded `<WebView#id>` forward in history.
    pub fn webview_go_forward(mut self, id: str)
    /// Reloads the embedded `<WebView#id>`.
    pub fn webview_reload(mut self, id: str)
    /// Opens a native OS file-open dialog (`GtkFileDialog` / `NSOpenPanel`) and returns selected path or `""`.
    pub fn open_file_dialog(mut self, title: str, filters: str) -> str
    /// Opens a native OS file-save dialog and returns selected path or `""`.
    pub fn save_file_dialog(mut self, title: str, default_name: str) -> str
    /// Registers a window-wide keyboard event handler.
    pub fn on_key(mut self, cb: fn(UiEvent))
    /// Registers a callback invoked when the window is closed.
    pub fn on_close(mut self, cb: fn())
    /// Captures the rendered window to a PNG file at `path`. Returns `true` on success.
    pub fn screenshot(mut self, path: str) -> bool
    /// Closes this window.
    pub fn close(mut self)

    // --- Deterministic Headless & Live Inspection / Simulation APIs ---

    /// Mounts the reactive view tree and runs initial Flexbox/Grid layout without opening an OS window.
    pub fn mount_headless(mut self)
    /// Flushes dirty signals, reconciles the retained tree, advances animations by `dt_ms`, and re-layouts.
    pub fn step(mut self, dt_ms: i64)
    /// Simulates a pointer click at the center of element `#id`. Returns `true` if found and dispatched.
    pub fn click_id(mut self, id: str) -> bool
    /// Hit-tests and dispatches a pointer click at logical coordinates `(x, y)`.
    pub fn click_at(mut self, x: f64, y: f64) -> bool
    /// Dispatches a pointer move / hover enter & leave transition at `(x, y)`.
    pub fn hover_at(mut self, x: f64, y: f64)
    /// Dispatches a mouse wheel / trackpad scroll delta `(dx, dy)` at `(x, y)`.
    pub fn scroll_at(mut self, x: f64, y: f64, dx: f64, dy: f64)
    /// Updates the text value of input `#id` and triggers its `on_change` / `on_input` callback.
    pub fn type_into(mut self, id: str, text: str) -> bool
    /// Triggers the `on_submit` callback on input `#id`.
    pub fn submit_id(mut self, id: str) -> bool
    /// Simulates a JS `window.grace.postMessage(msg)` callback from `<WebView#id>`.
    pub fn send_webview_msg(mut self, id: str, msg: str) -> bool
    /// Dispatches a key press event (`key`, modifier bitmask `mods`).
    pub fn press_key(mut self, key: str, mods: i64)
    /// Returns computed layout `x` coordinate of element `#id`.
    pub fn box_x(self, id: str) -> f64
    /// Returns computed layout `y` coordinate of element `#id`.
    pub fn box_y(self, id: str) -> f64
    /// Returns computed layout width of element `#id`.
    pub fn box_w(self, id: str) -> f64
    /// Returns computed layout height of element `#id`.
    pub fn box_h(self, id: str) -> f64
    /// Returns current rendered text content of element `#id`.
    pub fn node_text(self, id: str) -> str
    /// Returns property `key` of retained element `#id`.
    pub fn node_prop(self, id: str, key: str) -> str
    /// Returns total number of retained nodes currently mounted in this window.
    pub fn node_count(self) -> i64
    /// Returns total number of reactive render passes executed so far.
    pub fn render_count(self) -> i64
    /// Returns number of active in-flight property/spring animations.
    pub fn active_animations(self) -> i64
    /// Serializes the full laid-out retained tree (geometry, styles, text, animations) as JSON.
    pub fn layout_json(self) -> str
}

/// Fine-grained reactive integer / float / boolean signal.
pub struct Signal

impl Signal {
    /// Creates a reactive signal initialized with `initial`.
    pub fn new(initial: i64) -> Signal
    /// Creates a reactive floating-point signal initialized with `initial`.
    pub fn from_f64(initial: f64) -> Signal
    /// Creates a reactive boolean signal initialized with `initial`.
    pub fn from_bool(initial: bool) -> Signal
    /// Reads the signal's `i64` value and subscribes the active render pass.
    pub fn get(self) -> i64
    /// Reads the signal's `f64` value and subscribes the active render pass.
    pub fn get_f64(self) -> f64
    /// Reads the signal's `bool` value and subscribes the active render pass.
    pub fn get_bool(self) -> bool
    /// Updates the `i64` value and schedules a batched UI update if changed.
    pub fn set(mut self, val: i64)
    /// Updates the `f64` value and schedules a batched UI update if changed.
    pub fn set_f64(mut self, val: f64)
    /// Updates the `bool` value and schedules a batched UI update if changed.
    pub fn set_bool(mut self, val: bool)
    /// Adds `delta` to the signal value, returning the new value.
    pub fn add(mut self, delta: i64) -> i64
    /// Flips a boolean signal (`0 <-> 1`), returning the new boolean value.
    pub fn toggle(mut self) -> bool
    /// Reads the `i64` value without registering a reactive subscription.
    pub fn peek(self) -> i64
    /// Registers a change listener invoked whenever the signal's value changes.
    pub fn on_change(mut self, cb: fn(i64))
}

/// Fine-grained reactive UTF-8 string signal.
pub struct StrSignal

impl StrSignal {
    /// Creates a reactive string signal initialized with `initial`.
    pub fn new(initial: str) -> StrSignal
    /// Reads the string value and subscribes the active render pass.
    pub fn get(self) -> str
    /// Updates the string value and schedules a batched UI update if changed.
    pub fn set(mut self, val: str)
    /// Reads the string value without registering a reactive subscription.
    pub fn peek(self) -> str
    /// Returns byte length of the current string value.
    pub fn len(self) -> i64
    /// Registers a change listener invoked whenever the string changes.
    pub fn on_change(mut self, cb: fn(str))
}

/// High-DPI 2D vector drawing context passed to `Canvas(on_draw: |ctx| { ... })`.
pub struct UiCanvas

impl UiCanvas {
    /// Returns canvas logical width.
    pub fn width(self) -> f64
    /// Returns canvas logical height.
    pub fn height(self) -> f64
    /// Fills the entire canvas with `color`.
    pub fn clear(mut self, color: Color)
    /// Draws a filled rectangle.
    pub fn fill_rect(mut self, x: f64, y: f64, w: f64, h: f64, color: Color)
    /// Draws a stroked rectangle outline.
    pub fn stroke_rect(mut self, x: f64, y: f64, w: f64, h: f64, line_w: f64, color: Color)
    /// Draws a filled rounded rectangle.
    pub fn fill_rounded_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, color: Color)
    /// Draws a stroked rounded rectangle outline.
    pub fn stroke_rounded_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, line_w: f64, color: Color)
    /// Draws a filled circle centered at `(cx, cy)`.
    pub fn fill_circle(mut self, cx: f64, cy: f64, r: f64, color: Color)
    /// Draws a stroked circle outline.
    pub fn stroke_circle(mut self, cx: f64, cy: f64, r: f64, line_w: f64, color: Color)
    /// Draws a line segment from `(x1, y1)` to `(x2, y2)`.
    pub fn line(mut self, x1: f64, y1: f64, x2: f64, y2: f64, line_w: f64, color: Color)
    /// Draws a rounded rectangle filled with a linear gradient from `c1` to `c2` at `angle_deg`.
    pub fn fill_gradient_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, c1: Color, c2: Color, angle_deg: f64)
    /// Draws anti-aliased text at `(x, y)` using the platform font engine (Pango / CoreText).
    pub fn fill_text(mut self, x: f64, y: f64, text: str, font_size: f64, color: Color)
    /// Starts a new vector path.
    pub fn begin_path(mut self)
    /// Moves path cursor to `(x, y)`.
    pub fn move_to(mut self, x: f64, y: f64)
    /// Adds a straight line segment to `(x, y)`.
    pub fn line_to(mut self, x: f64, y: f64)
    /// Closes the current vector path.
    pub fn close_path(mut self)
    /// Fills the current vector path with `color`.
    pub fn fill_path(mut self, color: Color)
    /// Strokes the current vector path with `line_w` and `color`.
    pub fn stroke_path(mut self, line_w: f64, color: Color)
    /// Pushes the current transform & clip state onto the canvas stack.
    pub fn save(mut self)
    /// Restores the previously saved canvas state.
    pub fn restore(mut self)
    /// Translates the canvas coordinate origin by `(dx, dy)`.
    pub fn translate(mut self, dx: f64, dy: f64)
    /// Scales the canvas coordinate system by `(sx, sy)`.
    pub fn scale(mut self, sx: f64, sy: f64)
    /// Rotates the canvas coordinate system by `rad` radians.
    pub fn rotate(mut self, rad: f64)
}

/// UI input/pointer/keyboard event payload passed to event callbacks.
pub struct UiEvent

impl UiEvent {
    /// Returns event kind (`"click"`, `"keydown"`, `"keyup"`, `"hover"`, `"scroll"`, `"change"`, `"submit"`, `"message"`).
    pub fn kind(self) -> str
    /// Returns `#id` of the target element (or `""`).
    pub fn target_id(self) -> str
    /// Returns normalized key name (e.g. `"Enter"`, `"Escape"`, `"Tab"`, `"ArrowUp"`, `"a"`).
    pub fn key(self) -> str
    /// Returns text payload associated with the event (typed text, WebView message, etc.).
    pub fn text(self) -> str
    /// Returns pointer `x` coordinate in logical pixels.
    pub fn x(self) -> f64
    /// Returns pointer `y` coordinate in logical pixels.
    pub fn y(self) -> f64
    /// Returns horizontal delta (e.g. scroll wheel `dx`).
    pub fn dx(self) -> f64
    /// Returns vertical delta (e.g. scroll wheel `dy`).
    pub fn dy(self) -> f64
    /// Returns modifier key bitmask (`MOD_SHIFT | MOD_CTRL | MOD_ALT | MOD_META`).
    pub fn mods(self) -> i64
    /// Returns `true` if Control modifier is held.
    pub fn ctrl(self) -> bool
    /// Returns `true` if Shift modifier is held.
    pub fn shift(self) -> bool
    /// Returns `true` if Alt/Option modifier is held.
    pub fn alt(self) -> bool
    /// Returns `true` if Super/Command modifier is held.
    pub fn meta(self) -> bool
}

/// Returns the default native UI backend name for the current platform (`"gtk4"`, `"appkit"`, `"web"`, or `"headless"`).
pub fn backend() -> str {
    __rt.nui_default_backend()
}

/// Executes `cb` inside a reactive batch so multiple signal updates coalesce into a single re-render.
pub fn batch(cb: fn()) {
    __rt.nui_batch(cb)
}
