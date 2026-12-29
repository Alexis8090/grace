// examples/native_ui_studio.grace — Grace Native UI Flagship Showcase ("Grace Studio")
//
// Demonstrates everything that makes Grace Native UI beat nsh.dev:
//   - Compile-time `ui { ... }` DSL + Tailwind utility classes + dark/light mode
//   - Fine-grained reactive `Signal` & `StrSignal` with zero JS VM and zero GC
//   - Flexbox + CSS Grid + ZStack layered compositing
//   - Spring-physics Switch, Checkbox, Slider, Progress bar & native OS Input
//   - High-DPI 2D vector `Canvas` with animated real-time waveform & gradient bars
//   - Embedded native `<WebView>` (WebKitGTK 6.0 on Linux / WKWebView on macOS)
//     with rounded clipping, JS<->Grace `window.grace.postMessage()` IPC, AND a
//     floating native Grace overlay badge composited cleanly on top!
//
// Run interactively:
//   grace run examples/native_ui_studio.grace
//
// Automated live window screenshot suite (Wayland/GTK 4 or macOS AppKit):
//   grace run examples/native_ui_studio.grace -- --screenshot-dir /tmp/grace_ui_shots

use std.str
use std.sys
use std.fs
use std.ui
use std.ui.{App, Window, Signal, StrSignal, UiCanvas, UiEvent}
use std.web.{UiNode}

fn webview_demo_html(dark: bool) -> str {
    let bg = if dark { "#0c0e14" } else { "#f8fafc" }
    let card = if dark { "#151925" } else { "#ffffff" }
    let fg = if dark { "#e4e4e7" } else { "#18181b" }
    let muted = if dark { "#94a3b8" } else { "#52525b" }
    let bdr = if dark { "#27272a" } else { "#e4e4e7" }
    html {
        html {
            head {
                meta(charset: "utf-8")
                style {
                    @raw("*{box-sizing:border-box;font-family:-apple-system,BlinkMacSystemFont,'Inter',sans-serif}body{margin:0;padding:28px;background:$bg;color:$fg}.hero{background:linear-gradient(135deg,#4f46e5,#9333ea,#ec4899);padding:26px;border-radius:16px;color:#fff;margin-bottom:20px;box-shadow:0 12px 30px rgba(79,70,229,0.28)}.hero h1{margin:0 0 8px;font-size:24px}.hero p{margin:0;opacity:.92;font-size:14px}.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:14px;margin-bottom:20px}.card{background:$card;border:1px solid $bdr;border-radius:14px;padding:16px}.card h3{margin:0 0 6px;font-size:13px;color:$muted;text-transform:uppercase;letter-spacing:.04em}.card .v{font-size:22px;font-weight:700}.row{display:flex;gap:12px;align-items:center}button{background:#6366f1;color:#fff;border:0;padding:10px 16px;border-radius:10px;font-weight:600;cursor:pointer;font-size:13px}button:hover{background:#4f46e5}#log{color:$muted;font-size:13px}")
                }
            }
            body {
                div.hero {
                    h1 { "Embedded Native WebView inside Grace" }
                    p { "Rendered natively via WKWebView (macOS) / WebKitGTK 6.0 (Linux) with rounded corners, zero-airspace native overlays, and bidirectional JS <-> Grace IPC." }
                }
                div.grid {
                    div.card { h3 { "Engine" } div.v { "Pure Grace" } }
                    div.card { h3 { "JS VM Overhead" } div.v { "0 KB" } }
                    div.card { h3 { "IPC Bridge" } div.v { "window.grace" } }
                }
                div.row {
                    button#ping(onclick: "sendPing()") { "Send Message to Grace Native" }
                    span#log { "Click to trigger window.grace.postMessage()" }
                }
                script {
                    @raw("let n=0;function sendPing(){n++;const msg='Hello from WebView #'+n;document.getElementById('log').textContent='Sent: '+msg;if(window.grace){window.grace.postMessage(msg);}}")
                }
            }
        }
    }
}

fn nav_button(id: str, label: str, active: bool, dark: bool, on_press: fn()) -> UiNode {
    let cls = if active {
        "w-full px-3 py-2.5 rounded-lg bg-indigo-600 text-white font-semibold justify-start"
    } else if dark {
        "w-full px-3 py-2.5 rounded-lg hover:bg-zinc-800 text-zinc-300 font-medium justify-start"
    } else {
        "w-full px-3 py-2.5 rounded-lg hover:bg-zinc-200 text-zinc-700 font-medium justify-start"
    }
    ui {
        Button(id: id, class: cls, on_click: on_press) { { label } }
    }
}

fn metric_card(title: str, value: str, sub: str, accent: str, dark: bool) -> UiNode {
    let card_cls = if dark {
        "p-4 rounded-xl bg-zinc-900 border border-zinc-800 shadow-sm gap-1"
    } else {
        "p-4 rounded-xl bg-white border border-zinc-200 shadow-sm gap-1"
    }
    let sub_cls = if dark { "text-xs text-zinc-400" } else { "text-xs text-zinc-500" }
    ui {
        VStack(class: card_cls) {
            Text(class: sub_cls) { { title } }
            Text(class: "text-2xl font-bold", color: accent) { { value } }
            Text(class: sub_cls) { { sub } }
        }
    }
}

fn main() -> i64 {
    let app = App.new("Grace Studio")
    let win = app.window("Grace Studio — Native UI", 1080, 720)
    win.min_size(760, 520)
    win.set_theme("dark")

    let tab        = Signal.new(0)
    let count      = Signal.new(42)
    let dark_sig   = Signal.from_bool(true)
    let spring_on  = Signal.from_bool(true)
    let agree      = Signal.from_bool(true)
    let slider_val = Signal.from_f64(68.0)
    let phase      = Signal.new(0)
    let name_sig   = StrSignal.new("Grace Native")
    let wv_msg     = StrSignal.new("No WebView messages yet")
    let status_msg = StrSignal.new("Ready")

    let backend_name = app.backend()
    let has_wv = app.is_webview_available()
    let wv_label = if has_wv { "Native WebView Ready" } else { "WebView Fallback" }

    // Parse optional `--screenshot-dir <dir>` for automated visual verification
    var shot_dir: str = ""
    let argc = sys.argc()
    var ai: i64 = 1
    while ai < argc {
        if str.eq(sys.arg(ai), "--screenshot-dir") && ai + 1 < argc {
            shot_dir = sys.arg(ai + 1)
        }
        ai += 1
    }

    // Subtle animation driver for the 2D Canvas waveform
    let _ = app.on_interval(40, || {
        if tab.peek() == 1 {
            let _ = phase.add(1)
        }
    })

    // Keyboard shortcuts (1/2/3 switch tabs, Cmd/Ctrl+D toggles theme)
    win.on_key(|ev| {
        let k = ev.key()
        if str.eq(k, "1") { tab.set(0) }
        else if str.eq(k, "2") { tab.set(1) }
        else if str.eq(k, "3") { tab.set(2) }
        else if str.eq(k, "d") && (ev.ctrl() || ev.meta()) {
            let next = dark_sig.toggle()
            win.set_theme(if next { "dark" } else { "light" })
        }
    })

    win.render(|| {
        let active_tab = tab.get()
        let c = count.get()
        let dark = dark_sig.get_bool()
        let spr = spring_on.get_bool()
        let ag = agree.get_bool()
        let sv = slider_val.get_f64()
        let sv_int = sv as i64
        let ph = phase.get()
        let nm = name_sig.get()
        let last_wv = wv_msg.get()
        let st_txt = status_msg.get()
        let rcount = win.render_count()

        let root_cls = if dark { "w-full h-full bg-zinc-950 text-zinc-100" } else { "w-full h-full bg-zinc-50 text-zinc-900" }
        let side_cls = if dark { "w-60 h-full p-4 gap-2 bg-zinc-900 border-r border-zinc-800" } else { "w-60 h-full p-4 gap-2 bg-zinc-100 border-r border-zinc-200" }
        let panel_cls = if dark { "p-5 rounded-2xl bg-zinc-900 border border-zinc-800 gap-4 shadow-md" } else { "p-5 rounded-2xl bg-white border border-zinc-200 gap-4 shadow-md" }
        let muted_cls = if dark { "text-xs text-zinc-400" } else { "text-xs text-zinc-500" }
        let btn_sec = if dark { "px-3.5 py-2 rounded-lg bg-zinc-800 hover:bg-zinc-700 text-zinc-100" } else { "px-3.5 py-2 rounded-lg bg-zinc-200 hover:bg-zinc-300 text-zinc-900" }
        let input_cls = if dark { "w-80 rounded-lg bg-zinc-950 border border-zinc-700 focus:border-indigo-500 text-zinc-100" } else { "w-80 rounded-lg bg-zinc-50 border border-zinc-300 focus:border-indigo-500 text-zinc-900" }

        ui {
            HStack#root(class: root_cls) {
                // Sidebar
                VStack#sidebar(class: side_cls) {
                    HStack(class: "items-center gap-2.5 pb-3") {
                        Box(w: 28, h: 28, class: "rounded-lg bg-gradient-to-br from-indigo-500 to-pink-500 items-center justify-center") {
                            Text(class: "text-sm font-bold text-white") { "G" }
                        }
                        VStack(class: "gap-0") {
                            Text(class: "text-base font-bold") { "Grace Studio" }
                            Text(class: muted_cls) { "Native UI • $backend_name" }
                        }
                    }
                    Divider(class: "mb-1")

                    @nav_button("nav-overview", "Overview & Controls", active_tab == 0, dark, || { tab.set(0) })
                    @nav_button("nav-canvas",   "2D Vector Canvas",    active_tab == 1, dark, || { tab.set(1) })
                    @nav_button("nav-webview",  "Embedded WebView",    active_tab == 2, dark, || { tab.set(2) })

                    Spacer

                    VStack(class: if dark { "p-3 rounded-xl bg-zinc-950 border border-zinc-800 gap-2.5" } else { "p-3 rounded-xl bg-white border border-zinc-200 gap-2.5" }) {
                        HStack(class: "justify-between items-center") {
                            Text(class: "text-sm font-medium") { "Dark Theme" }
                            Switch#theme-sw(checked: dark, on_toggle: |v| {
                                dark_sig.set_bool(v)
                                win.set_theme(if v { "dark" } else { "light" })
                            })
                        }
                        Text(class: muted_cls) { "Status: $st_txt" }
                        Text(class: muted_cls) { "Backend: $backend_name • $wv_label" }
                    }
                }

                // Main Content Area
                ScrollView#content(class: "flex-1 h-full p-7 gap-5") {
                    if active_tab == 0 {
                        // Hero Banner
                        VStack(class: "p-6 rounded-2xl bg-gradient-to-br from-indigo-600 to-purple-600 shadow-lg gap-2") {
                            HStack(class: "justify-between items-center") {
                                Badge(class: "bg-white/20 text-white") { "100% NATIVE GRACE • ZERO JS VM" }
                                Badge(class: "bg-black/25 text-white") { "Renders: $rcount" }
                            }
                            Text(class: "text-3xl font-bold text-white") { "Hello, $nm!" }
                            Text(class: "text-sm text-indigo-100") { "Compiled directly to native LLVM machine code with GDK 4 / GSK on Linux and AppKit / CoreText / WKWebView on macOS." }
                        }

                        // Metric Grid (CSS Grid 3 columns)
                        Grid(cols: 3, gap: 14) {
                            @metric_card("Signal Counter", "$c", "Fine-grained reactive state", "#818cf8", dark)
                            @metric_card("Slider Power", "$sv_int%", "Spring-interpolated progress", "#34d399", dark)
                            @metric_card("Platform Shell", backend_name, wv_label, "#f472b6", dark)
                        }

                        // Interactive Controls Panel
                        VStack(class: panel_cls) {
                            Text(class: "text-lg font-semibold") { "Interactive Controls & Native Inputs" }
                            HStack(class: "gap-3 items-center") {
                                Button#dec(class: btn_sec, on_click: || { let _ = count.add(-1) }) { "-1" }
                                Button#inc(class: "px-4 py-2 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white font-semibold", on_click: || { let _ = count.add(1) }) { "+1 Increment" }
                                Button#reset(class: btn_sec, on_click: || { count.set(42); slider_val.set_f64(68.0); status_msg.set("Reset") }) { "Reset" }
                                Spacer
                                Button#copy(class: btn_sec, on_click: || {
                                    app.clipboard_set("Grace Studio count=$c")
                                    status_msg.set("Copied to clipboard!")
                                }) { "Copy Summary" }
                            }

                            HStack(class: "gap-6 items-center") {
                                VStack(class: "gap-1.5") {
                                    Text(class: muted_cls) { "Live Native TextField (StrSignal)" }
                                    Input#name-input(
                                        value: nm,
                                        placeholder: "Enter title...",
                                        class: input_cls,
                                        on_change: |v| { name_sig.set(v) },
                                        on_submit: |v| { status_msg.set(str.concat("Submitted: ", v)) }
                                    )
                                }
                                VStack(class: "flex-1 gap-2") {
                                    HStack(class: "justify-between items-center") {
                                        Text(class: muted_cls) { "Animated Progress & Slider ($sv_int%)" }
                                        HStack(class: "gap-3 items-center") {
                                            Switch#spr-sw(checked: spr, on_toggle: |v| { spring_on.set_bool(v) })
                                            Checkbox#ag-cb(checked: ag, on_toggle: |v| { agree.set_bool(v) })
                                        }
                                    }
                                    Slider#power-slider(class: "w-full", min: 0, max: 100, value: sv, on_slide: |v| { slider_val.set_f64(v) })
                                    Progress#power-bar(class: "w-full", value: sv, max: 100, color: "#6366f1")
                                }
                            }
                        }
                    } else if active_tab == 1 {
                        // 2D Vector Canvas Tab
                        VStack(class: panel_cls) {
                            HStack(class: "justify-between items-center") {
                                VStack(class: "gap-0.5") {
                                    Text(class: "text-xl font-bold") { "High-DPI Native 2D Vector Canvas" }
                                    Text(class: muted_cls) { "Rendered natively via Cairo/GSK (Linux) and CoreGraphics (macOS) with zero WebView overhead." }
                                }
                                Button(class: "px-3.5 py-2 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white", on_click: || { let _ = phase.add(5) }) { "Step Wave" }
                            }
                            Canvas#viz(class: "w-full rounded-xl border border-zinc-800", h: 380, on_draw: |ctx| {
                                let w = ctx.width()
                                let h = ctx.height()
                                ctx.clear(if dark { "#09090b" } else { "#f8fafc" })

                                // Subtle grid lines
                                let grid_col = if dark { "#1e2028" } else { "#e2e8f0" }
                                var gy: i64 = 1
                                while gy < 5 {
                                    let yy = (h / 5.0) * (gy as f64)
                                    ctx.line(20.0, yy, w - 20.0, yy, 1.0, grid_col)
                                    gy += 1
                                }

                                // 12 live gradient spectrum bars
                                let nbars: i64 = 12
                                let bar_area = w - 80.0
                                let slot = bar_area / (nbars as f64)
                                var bi: i64 = 0
                                while bi < nbars {
                                    let idx = ((bi * 3 + ph) % 16) as f64
                                    let wave = if idx < 8.0 { idx / 8.0 } else { (16.0 - idx) / 8.0 }
                                    let bh = 36.0 + wave * (h - 140.0) * (sv / 100.0 + 0.25)
                                    let bx = 40.0 + (bi as f64) * slot + 6.0
                                    let by = h - 48.0 - bh
                                    ctx.fill_gradient_rect(bx, by, slot - 12.0, bh, 8.0, "#6366f1", "#ec4899", 180.0)
                                    bi += 1
                                }

                                // Smooth overlay polyline & glowing nodes
                                ctx.begin_path()
                                bi = 0
                                while bi < nbars {
                                    let idx = ((bi * 2 + ph + 4) % 16) as f64
                                    let wave = if idx < 8.0 { idx / 8.0 } else { (16.0 - idx) / 8.0 }
                                    let px = 40.0 + (bi as f64) * slot + slot * 0.5
                                    let py = 72.0 + (1.0 - wave) * (h * 0.42)
                                    if bi == 0 { ctx.move_to(px, py) } else { ctx.line_to(px, py) }
                                    bi += 1
                                }
                                ctx.stroke_path(2.5, "#34d399")
                                bi = 0
                                while bi < nbars {
                                    let idx = ((bi * 2 + ph + 4) % 16) as f64
                                    let wave = if idx < 8.0 { idx / 8.0 } else { (16.0 - idx) / 8.0 }
                                    let px = 40.0 + (bi as f64) * slot + slot * 0.5
                                    let py = 72.0 + (1.0 - wave) * (h * 0.42)
                                    ctx.fill_circle(px, py, 4.5, "#34d399")
                                    bi += 1
                                }

                                ctx.fill_text(40.0, 22.0, "Grace Native Vector Pipeline • 60/120Hz", 14.0, if dark { "#e4e4e7" } else { "#18181b" })
                            })
                        }
                    } else {
                        // Embedded Native WebView Tab (with rounded corners + floating overlay badge!)
                        VStack(class: "flex-1 gap-3") {
                            HStack(class: "justify-between items-center") {
                                VStack(class: "gap-0.5") {
                                    Text(class: "text-xl font-bold") { "Embedded Native WebView + Floating Overlay" }
                                    Text(class: muted_cls) { "IPC Status: $last_wv" }
                                }
                                HStack(class: "gap-2") {
                                    Button(class: btn_sec, on_click: || {
                                        win.webview_load_html("browser", webview_demo_html(dark), "https://grace.local/")
                                    }) { "Local Bridge Demo" }
                                    Button(class: "px-3.5 py-2 rounded-lg bg-indigo-600 hover:bg-indigo-500 text-white", on_click: || {
                                        win.webview_eval_js("browser", "if(typeof sendPing==='function'){sendPing();}")
                                    }) { "Eval JS Ping" }
                                }
                            }
                            ZStack(class: "flex-1 relative rounded-2xl border border-zinc-800 overflow-hidden", min_h: 480) {
                                WebView#browser(
                                    html: webview_demo_html(dark),
                                    class: "w-full h-full rounded-2xl",
                                    on_message: |m| { wv_msg.set(m); status_msg.set(m) }
                                )
                                // Floating native Grace badge composited cleanly ABOVE the WebView (zero airspace!)
                                HStack#wv-overlay(
                                    position: "absolute", top: 14, right: 14, z_index: 20,
                                    class: "px-3 py-1.5 rounded-full bg-zinc-950/85 border border-indigo-500/60 shadow-lg items-center gap-2"
                                ) {
                                    Box(w: 8, h: 8, class: "rounded-full bg-emerald-400")
                                    Text(class: "text-xs font-semibold text-white") { "Native Grace Overlay" }
                                }
                            }
                        }
                    }
                }
            }
        }
    })

    // Automated live screenshot harness for Linux GTK 4 & macOS AppKit visual verification!
    if str.len(shot_dir) > 0 {
        let _ = fs.mkdir_all(shot_dir)
        let d = shot_dir
        let _ = app.after(450, || {
            let _ = win.screenshot(fs.path_join(d, "01_overview_dark.png"))
            tab.set(1)
            let _ = phase.add(3)
        })
        let _ = app.after(850, || {
            let _ = win.screenshot(fs.path_join(d, "02_canvas_dark.png"))
            tab.set(2)
        })
        let _ = app.after(1650, || {
            win.webview_eval_js("browser", "if(typeof sendPing==='function'){sendPing();}")
        })
        let _ = app.after(2050, || {
            let _ = win.screenshot(fs.path_join(d, "03_webview_dark.png"))
            tab.set(0)
            dark_sig.set_bool(false)
            win.set_theme("light")
        })
        let _ = app.after(2550, || {
            let _ = win.screenshot(fs.path_join(d, "04_overview_light.png"))
            app.quit()
        })
    }

    app.run()
}
