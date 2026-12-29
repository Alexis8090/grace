//! Grace Native Cross-Platform UI Framework (`std.ui`).
//!
//! Zero-JS-VM, zero-GC, zero-external-toolchain native UI powered by Grace's compile-time
//! `ui { ... }` DSL, Tailwind-style utility classes, Flexbox + CSS Grid layout, fine-grained
//! reactive signals, frame-clock spring/easing animations, 2D Canvas, and native WebView embedding:
//!
//! - **Linux:** GDK 4 / GTK 4 + GPU-accelerated GSK scene graph + Pango/Cairo + lazy WebKitGTK 6.0 (pure C `dlopen`)
//! - **macOS:** AppKit + QuartzCore (`CALayer`) + CoreGraphics/CoreText + `WKWebView` (pure C ObjC runtime `dlopen`)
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
    /// Returns the active platform backend (`"gtk4"`, `"appkit"`, or `"headless"`).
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
    pub fn clear(mut self, color: str)
    /// Draws a filled rectangle.
    pub fn fill_rect(mut self, x: f64, y: f64, w: f64, h: f64, color: str)
    /// Draws a stroked rectangle outline.
    pub fn stroke_rect(mut self, x: f64, y: f64, w: f64, h: f64, line_w: f64, color: str)
    /// Draws a filled rounded rectangle.
    pub fn fill_rounded_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, color: str)
    /// Draws a stroked rounded rectangle outline.
    pub fn stroke_rounded_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, line_w: f64, color: str)
    /// Draws a filled circle centered at `(cx, cy)`.
    pub fn fill_circle(mut self, cx: f64, cy: f64, r: f64, color: str)
    /// Draws a stroked circle outline.
    pub fn stroke_circle(mut self, cx: f64, cy: f64, r: f64, line_w: f64, color: str)
    /// Draws a line segment from `(x1, y1)` to `(x2, y2)`.
    pub fn line(mut self, x1: f64, y1: f64, x2: f64, y2: f64, line_w: f64, color: str)
    /// Draws a rounded rectangle filled with a linear gradient from `c1` to `c2` at `angle_deg`.
    pub fn fill_gradient_rect(mut self, x: f64, y: f64, w: f64, h: f64, radius: f64, c1: str, c2: str, angle_deg: f64)
    /// Draws anti-aliased text at `(x, y)` using the platform font engine (Pango / CoreText).
    pub fn fill_text(mut self, x: f64, y: f64, text: str, font_size: f64, color: str)
    /// Starts a new vector path.
    pub fn begin_path(mut self)
    /// Moves path cursor to `(x, y)`.
    pub fn move_to(mut self, x: f64, y: f64)
    /// Adds a straight line segment to `(x, y)`.
    pub fn line_to(mut self, x: f64, y: f64)
    /// Closes the current vector path.
    pub fn close_path(mut self)
    /// Fills the current vector path with `color`.
    pub fn fill_path(mut self, color: str)
    /// Strokes the current vector path with `line_w` and `color`.
    pub fn stroke_path(mut self, line_w: f64, color: str)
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

/// Returns the default native UI backend name for the current platform (`"gtk4"`, `"appkit"`, or `"headless"`).
pub fn backend() -> str {
    __rt.nui_default_backend()
}

/// Executes `cb` inside a reactive batch so multiple signal updates coalesce into a single re-render.
pub fn batch(cb: fn()) {
    __rt.nui_batch(cb)
}

/// Formats RGB channels `(0..255)` as a CSS hex color (`"#rrggbb"`).
pub fn color_hex(r: i64, g: i64, b: i64) -> str {
    __rt.nui_color_hex(r, g, b)
}

/// Formats RGBA channels (`r,g,b` in `0..255`, `a` in `0.0..1.0`) as `"rgba(r,g,b,a)"`.
pub fn rgba(r: i64, g: i64, b: i64, a: f64) -> str {
    __rt.nui_rgba(r, g, b, a)
}
