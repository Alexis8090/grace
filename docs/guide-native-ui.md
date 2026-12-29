# Guide: Native Cross-Platform Desktop UI (`std.ui` + `ui { ... }`)

Grace includes a **100% native, zero-JS-VM, zero-external-toolchain desktop UI framework** built directly on Grace's compile-time `ui { ... }` View DSL:

- **Linux:** Native **GDK 4 / GTK 4 + GPU-accelerated GSK (`GskRenderNode`) + Pango/Cairo + lazy WebKitGTK 6.0**, loaded dynamically via pure-C `dlopen` (zero GTK dev headers or `-lgtk-4` link flags needed at compile time, works across GTK 4.6 through 4.24+).
- **macOS:** Native **AppKit + QuartzCore (`CALayer`) + CoreGraphics/CoreText + `WKWebView`**, loaded via pure-C Objective-C runtime + `dlopen` (zero `.m` files or `-framework` linker flags, ARM64 & x86_64 ABI-safe).
- **Web (`--target web`):** **WebAssembly (`wasm32-wasi`, ~110 KB stripped) + zero-dependency Browser DOM host** — compiles the exact same Grace UI app to real browser DOM (`<button>`, `<input>`, `<textarea>`, HiDPI `<canvas>`, `<iframe>` WebView with `window.grace.postMessage()` IPC), with zero JS VM, zero Node/npm/Vite, and optional single-file standalone `.html` output.
- **Headless:** Deterministic layout, event simulation, animation stepping, and JSON layout inspection for sub-5 ms `grace test` UI suites.

## Quick Start

```grace
use std.ui.{App, Signal, StrSignal, Color, Style}
use std.web.{UiNode}

fn main() -> i64 {
    let count = Signal.new(0)
    let name  = StrSignal.new("Grace")

    let app = App.new("Counter")
    let win = app.window("Grace Counter", 640, 420)

    let root = Style.new().fill().p(32).center().bg(Color.hex(0x09090b)).color(Color.hex(0xf4f4f5))
    let btn  = Style.new().px(16).py(8).radius(10).bg(Color.hex(0x27272a)).hover(Style.new().bg(Color.hex(0x3f3f46)))
    let pri  = btn.bg(Color.hex(0x4f46e5)).color(Color.white()).hover(Style.new().bg(Color.hex(0x6366f1)))

    win.render(|| {
        let c = count.get()
        let nm = name.get()
        ui {
            VStack(gap: 20, style: root) {
                Text(style: Style.new().font_size(30).bold()) { "Hello, $nm! ($c)" }
                Input(
                    value: nm,
                    placeholder: "Your name...",
                    style: Style.new().w(260).radius(10).bg(Color.hex(0x18181b)).border(1, Color.hex(0x3f3f46)),
                    on_change: |v| { name.set(v) }
                )
                HStack(gap: 12) {
                    Button(style: btn, on_click: || { let _ = count.add(-1) }) { "-" }
                    Button(style: pri, on_click: || { let _ = count.add(1) }) { "+" }
                }
            }
        }
    })

    app.run()
}
```

Compile and run in milliseconds on desktop or in any web browser:

```bash
# Native desktop (Linux GDK 4 / GTK 4 or macOS AppKit)
grace run examples/native_ui_studio.grace
grace build examples/native_ui_studio.grace --release -o grace-studio

# Web browser (WebAssembly + real Browser DOM — same source code!)
grace run examples/native_ui_studio.grace --target web --port 8080
grace build examples/native_ui_studio.grace --target web --release -o dist
grace build examples/native_ui_studio.grace --target web --release -o grace-studio.html
```

## Core Architecture

1. **Compile-Time `ui { ... }` DSL + Order-Independent `Style` & `Color`:**
   - Supports semantic elements (`VStack`, `HStack`, `ZStack`, `Grid`, `Box`, `Card`, `ScrollView`, `Spacer`, `Divider`, `Badge`, `Text`, `Button`, `Input`, `PasswordInput`, `TextArea`, `Switch`, `Checkbox`, `Slider`, `Progress`, `Image`, `Canvas`, `WebView`).
   - **First-class immutable `Style` values** (`style: Style.new().p(16).bg(Color.hex(0x18181b)).radius(12)`):
     - **Zero runtime string parsing** — every dimension, color, border, shadow, gradient, transform, and transition is a typed value, so arbitrary dynamic runtime values (`w(user_width)`, `bg(Color.parse(user_hex))`) work identically to static constants.
     - **Order-independent box model** — `p()`/`px()`/`py()` is always inner padding, `m()` is always outer margin, and `bg`/`radius`/`border`/`shadow` always composite in the proper visual order regardless of method call order.
     - **No receiver-scope traps** — `.flex(1)`, `.align_self("center")`, `.absolute().top(12).right(16)`, and `.z_index(20)` live directly on `Style`.
     - **Built-in state & theme overrides** — `.hover(st)`, `.active(st)`, `.focus(st)`, `.dark(st)`, `.light(st)` (including nested `.dark(Style.new()...hover(...))`) and `.merge(other)` for composable design systems.
     - **Container `gap` ergonomics** — pass `gap:` / `gap_x:` / `gap_y:` directly on `VStack`, `HStack`, `Grid`, and `ScrollView` (plus `cols:` on `Grid`).
   - **Zero-allocation packed `Color`:** `Color.hex(0x6366f1)`, `Color.hexa(0x6366f1cc)`, `Color.rgb(r, g, b)`, `Color.rgba(r, g, b, a)`, `Color.parse(str)`, `Color.white()`, `Color.black()`, `Color.transparent()`, and `c.alpha(0.5)` — shared cleanly by both `Style` and `UiCanvas`.
   - Inline capturing closures directly in attributes (`on_click: || { ... }`, `on_change: |v| { ... }`, `on_toggle: |b| { ... }`, `on_slide: |v| { ... }`, `on_draw: |ctx| { ... }`, `on_message: |m| { ... }`).

2. **Fine-Grained Reactivity & Keyed Reconciliation:**
   - `Signal` and `StrSignal` automatically subscribe the active window on `.get()` and schedule coalesced re-renders on `.set()`.
   - Use `ui.batch(|| { ... })` to coalesce multiple mutations into a single render pass.
   - Retained elements are reconciled by `key` / `#id` / position, preserving native widgets (`GtkEntry`, `NSTextField`, `WebKitWebView`, `WKWebView`), keyboard focus, scroll offsets, and in-flight spring animations.

3. **Native Embedded `WebView` with Zero Airspace Bugs:**
   - Uses `WebKitWebView` (GTK 4 GSK rounded clip + sibling overlays) on Linux, `WKWebView` (`CALayer` rounded corners + `GraceOverlayView`) on macOS, and sandboxed `<iframe>` on Web.
   - Automatically injects `window.grace.postMessage(msg)` for JS-to-Grace IPC (`on_message: |m| { ... }`) and supports Grace-to-JS via `win.webview_eval_js(id, js)` across desktop and browser identically.
   - Loaded lazily via `dlopen` on desktop so apps without `<WebView>` pay zero WebKit RAM or dependency overhead.

4. **Deterministic Headless UI Testing:**
   - Call `win.mount_headless()`, `win.click_id(...)`, `win.type_into(...)`, `win.scroll_at(...)`, `win.step(dt_ms)`, `win.box_w(id)`, and `win.layout_json()` inside standard `test "..." { ... }` blocks with zero display server required. See [tests/native_ui_tests.grace](../tests/native_ui_tests.grace).
