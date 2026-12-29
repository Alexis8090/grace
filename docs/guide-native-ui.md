# Guide: Native Cross-Platform Desktop UI (`std.ui` + `ui { ... }`)

Grace includes a **100% native, zero-JS-VM, zero-external-toolchain desktop UI framework** built directly on Grace's compile-time `ui { ... }` View DSL:

- **Linux:** Native **GDK 4 / GTK 4 + GPU-accelerated GSK (`GskRenderNode`) + Pango/Cairo + lazy WebKitGTK 6.0**, loaded dynamically via pure-C `dlopen` (zero GTK dev headers or `-lgtk-4` link flags needed at compile time, works across GTK 4.6 through 4.24+).
- **macOS:** Native **AppKit + QuartzCore (`CALayer`) + CoreGraphics/CoreText + `WKWebView`**, loaded via pure-C Objective-C runtime + `dlopen` (zero `.m` files or `-framework` linker flags, ARM64 & x86_64 ABI-safe).
- **Headless:** Deterministic layout, event simulation, animation stepping, and JSON layout inspection for sub-5 ms `grace test` UI suites.

## Quick Start

```grace
use std.ui.{App, Signal, StrSignal}
use std.web.{UiNode}

fn main() -> i64 {
    let count = Signal.new(0)
    let name  = StrSignal.new("Grace")

    let app = App.new("Counter")
    let win = app.window("Grace Counter", 640, 420)

    win.render(|| {
        let c = count.get()
        let nm = name.get()
        ui {
            VStack(class: "w-full h-full p-8 gap-5 bg-zinc-950 text-zinc-100 justify-center items-center") {
                Text(class: "text-3xl font-bold") { "Hello, $nm! ($c)" }
                Input(
                    value: nm,
                    placeholder: "Your name...",
                    class: "w-64 rounded-lg bg-zinc-900 border border-zinc-700",
                    on_change: |v| { name.set(v) }
                )
                HStack(class: "gap-3") {
                    Button(class: "px-4 py-2 rounded-lg bg-zinc-800 hover:bg-zinc-700", on_click: || { let _ = count.add(-1) }) { "-" }
                    Button(class: "px-4 py-2 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white", on_click: || { let _ = count.add(1) }) { "+" }
                }
            }
        }
    })

    app.run()
}
```

Compile and run in milliseconds:

```bash
grace run examples/native_ui_studio.grace
grace build examples/native_ui_studio.grace --release -o grace-studio
```

## Core Architecture

1. **Compile-Time `ui { ... }` DSL + Tailwind Utility Classes:**
   - Supports semantic elements (`VStack`, `HStack`, `ZStack`, `Grid`, `Box`, `Card`, `ScrollView`, `Spacer`, `Divider`, `Badge`, `Text`, `Button`, `Input`, `PasswordInput`, `TextArea`, `Switch`, `Checkbox`, `Slider`, `Progress`, `Image`, `Canvas`, `WebView`).
   - Full Tailwind CSS utility parser: Flexbox (`flex-row`, `flex-col`, `flex-1`, `flex-wrap`, `justify-*`, `items-*`, `self-*`, `gap-*`), CSS Grid (`grid-cols-1..12`), spacing (`p-*`, `px-*`, `py-*`, `m-*`), sizing (`w-*`, `h-*`, `w-full`, `w-1/2`, `w-[320px]`), full Tailwind v3/v4 color palettes (`50..950` + `/opacity` + `[#hex]`), linear gradients (`bg-gradient-to-br from-... to-...`), borders, rounded corners, shadows, transforms, transitions (`duration-*`, `spring`), and composable state variants (`dark:`, `light:`, `hover:`, `active:`, `focus:`).
   - Inline capturing closures directly in attributes (`on_click: || { ... }`, `on_change: |v| { ... }`, `on_toggle: |b| { ... }`, `on_slide: |v| { ... }`, `on_draw: |ctx| { ... }`, `on_message: |m| { ... }`).

2. **Fine-Grained Reactivity & Keyed Reconciliation:**
   - `Signal` and `StrSignal` automatically subscribe the active window on `.get()` and schedule coalesced re-renders on `.set()`.
   - Use `ui.batch(|| { ... })` to coalesce multiple mutations into a single render pass.
   - Retained elements are reconciled by `key` / `#id` / position, preserving native widgets (`GtkEntry`, `NSTextField`, `WebKitWebView`, `WKWebView`), keyboard focus, scroll offsets, and in-flight spring animations.

3. **Native Embedded `WebView` with Zero Airspace Bugs:**
   - Uses `WebKitWebView` (GTK 4 GSK rounded clip + sibling overlays) on Linux and `WKWebView` (`CALayer` rounded corners + `GraceOverlayView`) on macOS.
   - Automatically injects `window.grace.postMessage(msg)` for JS-to-Grace IPC (`on_message: |m| { ... }`) and supports Grace-to-JS via `win.webview_eval_js(id, js)`.
   - Loaded lazily via `dlopen` so apps without `<WebView>` pay zero WebKit RAM or dependency overhead.

4. **Deterministic Headless UI Testing:**
   - Call `win.mount_headless()`, `win.click_id(...)`, `win.type_into(...)`, `win.scroll_at(...)`, `win.step(dt_ms)`, `win.box_w(id)`, and `win.layout_json()` inside standard `test "..." { ... }` blocks with zero display server required. See [tests/native_ui_tests.grace](../tests/native_ui_tests.grace).
