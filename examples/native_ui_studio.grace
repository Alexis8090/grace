// examples/native_ui_studio.grace — Grace Native UI Flagship Showcase ("Grace Studio")
//
// Demonstrates everything that makes Grace Native UI beat nsh.dev:
//   - Compile-time `ui { ... }` DSL + order-independent zero-parsing `Style` & `Color` values
//   - Built-in `.hover()`, `.active()`, `.focus()`, `.dark()`, `.light()` & `.merge()` composition
//   - Clean container `gap:` ergonomics (`VStack(gap: 16)`, `HStack(gap: 12)`, `Grid(cols: 3, gap: 14)`)
//   - Fine-grained reactive `Signal` & `StrSignal` with zero JS VM and zero GC
//   - Spring-physics Switch, Checkbox, Slider, Progress bar & native OS Input
//   - High-DPI 2D vector `Canvas` with typed `Color` gradient bars & live waveform
//   - Embedded native `<WebView>` (WebKitGTK 6.0 on Linux / WKWebView on macOS)
//     with rounded clipping, JS<->Grace `window.grace.postMessage()` IPC, AND a
//     floating native Grace overlay badge composited cleanly on top!
//
// Run interactively (Linux GTK 4 / macOS AppKit / Web browser):
//   grace run examples/native_ui_studio.grace
//   grace run examples/native_ui_studio.grace --target web --port 8080
//   grace build examples/native_ui_studio.grace --target web --release -o dist
//   grace build examples/native_ui_studio.grace --target web --release -o grace-studio.html
//
// Automated live window screenshot suite (Wayland/GTK 4 or macOS AppKit):
//   grace run examples/native_ui_studio.grace -- --screenshot-dir /tmp/grace_ui_shots

use std.str
use std.sys
use std.fs
use std.ui
use std.ui.{App, Window, Signal, StrSignal, Color, Style, UiCanvas, UiEvent}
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

fn nav_button(id: str, label: str, active: bool, on_press: fn()) -> UiNode {
    let base = Style.new().w_full().px(12).py(10).radius(10).justify("start")
    let st = if active {
        base.bg(Color.hex(0x4f46e5)).color(Color.white()).semibold()
    } else {
        base.color(Color.hex(0x3f3f46)).medium()
            .hover(Style.new().bg(Color.hex(0xe4e4e7)))
            .dark(
                Style.new()
                    .color(Color.hex(0xd4d4d8))
                    .hover(Style.new().bg(Color.hex(0x27272a)))
            )
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn metric_card(title: str, value: str, sub: str, accent: Color) -> UiNode {
    let card_st = Style.new()
        .p(16).radius(14)
        .bg(Color.white()).border(1, Color.hex(0xe4e4e7)).shadow_sm()
        .dark(Style.new().bg(Color.hex(0x18181b)).border(1, Color.hex(0x27272a)))
    let sub_st = Style.new()
        .font_size(11.5).color(Color.hex(0x71717a))
        .dark(Style.new().color(Color.hex(0xa1a1aa)))
    ui {
        VStack(gap: 4, style: card_st) {
            Text(style: sub_st) { { title } }
            Text(style: Style.new().font_size(24).bold().color(accent)) { { value } }
            Text(style: sub_st) { { sub } }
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

    // Reusable design-system styles — allocated once, zero per-frame string parsing!
    let root_style = Style.new()
        .fill().bg(Color.hex(0xfafafa)).color(Color.hex(0x18181b))
        .dark(Style.new().bg(Color.hex(0x09090b)).color(Color.hex(0xf4f4f5)))

    let side_style = Style.new()
        .w(240).h_full().p(16)
        .bg(Color.hex(0xf4f4f5)).border_r(1, Color.hex(0xe4e4e7))
        .dark(Style.new().bg(Color.hex(0x18181b)).border_r(1, Color.hex(0x27272a)))

    let side_card_style = Style.new()
        .p(12).radius(14)
        .bg(Color.white()).border(1, Color.hex(0xe4e4e7))
        .dark(Style.new().bg(Color.hex(0x09090b)).border(1, Color.hex(0x27272a)))

    let panel_style = Style.new()
        .p(20).radius(18)
        .bg(Color.white()).border(1, Color.hex(0xe4e4e7)).shadow_md()
        .dark(Style.new().bg(Color.hex(0x18181b)).border(1, Color.hex(0x27272a)))

    let muted_style = Style.new()
        .font_size(11.5).color(Color.hex(0x71717a))
        .dark(Style.new().color(Color.hex(0xa1a1aa)))

    let btn_primary = Style.new()
        .px(16).py(8).radius(10)
        .bg(Color.hex(0x4f46e5)).color(Color.white()).semibold()
        .hover(Style.new().bg(Color.hex(0x6366f1)))

    let btn_sec = Style.new()
        .px(14).py(8).radius(10)
        .bg(Color.hex(0xe4e4e7)).color(Color.hex(0x18181b))
        .hover(Style.new().bg(Color.hex(0xd4d4d8)))
        .dark(
            Style.new()
                .bg(Color.hex(0x27272a)).color(Color.hex(0xf4f4f5))
                .hover(Style.new().bg(Color.hex(0x3f3f46)))
        )

    let input_style = Style.new()
        .w(320).radius(10)
        .bg(Color.hex(0xfafafa)).border(1, Color.hex(0xd4d4d8)).color(Color.hex(0x18181b))
        .dark(Style.new().bg(Color.hex(0x09090b)).border(1, Color.hex(0x3f3f46)).color(Color.hex(0xf4f4f5)))
        .focus(Style.new().border_color(Color.hex(0x6366f1)))

    let hero_style = Style.new()
        .p(24).radius(18)
        .bg_gradient(135, Color.hex(0x4f46e5), Color.hex(0x9333ea))
        .shadow_lg()

    let logo_style = Style.new()
        .size(28, 28).radius(10).center()
        .bg_gradient(135, Color.hex(0x6366f1), Color.hex(0xec4899))

    let canvas_style = Style.new()
        .w_full().h(380).radius(14)
        .border(1, Color.hex(0xe4e4e7))
        .dark(Style.new().border(1, Color.hex(0x27272a)))

    let wv_stage_style = Style.new()
        .flex(1).min_h(480).relative().radius(18).overflow_hidden()
        .border(1, Color.hex(0xe4e4e7))
        .dark(Style.new().border(1, Color.hex(0x27272a)))

    let overlay_style = Style.new()
        .absolute().top(14).right(14).z_index(20)
        .px(12).py(6).radius_full().items("center")
        .bg(Color.hex(0x09090b).alpha(0.85))
        .border(1, Color.hex(0x6366f1).alpha(0.6))
        .shadow_lg()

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

        ui {
            HStack#root(style: root_style) {
                // Sidebar
                VStack#sidebar(gap: 8, style: side_style) {
                    HStack(gap: 10, style: Style.new().items("center").pb(12)) {
                        Box(style: logo_style) {
                            Text(style: Style.new().font_size(13).bold().color(Color.white())) { "G" }
                        }
                        VStack(gap: 0) {
                            Text(style: Style.new().font_size(14.5).bold()) { "Grace Studio" }
                            Text(style: muted_style) { "Native UI • $backend_name" }
                        }
                    }
                    Divider(style: Style.new().mb(4))

                    @nav_button("nav-overview", "Overview & Controls", active_tab == 0, || { tab.set(0) })
                    @nav_button("nav-canvas",   "2D Vector Canvas",    active_tab == 1, || { tab.set(1) })
                    @nav_button("nav-webview",  "Embedded WebView",    active_tab == 2, || { tab.set(2) })

                    Spacer

                    VStack(gap: 10, style: side_card_style) {
                        HStack(style: Style.new().justify("between").items("center")) {
                            Text(style: Style.new().font_size(13).medium()) { "Dark Theme" }
                            Switch#theme-sw(checked: dark, on_toggle: |v| {
                                dark_sig.set_bool(v)
                                win.set_theme(if v { "dark" } else { "light" })
                            })
                        }
                        Text(style: muted_style) { "Status: $st_txt" }
                        Text(style: muted_style) { "Backend: $backend_name • $wv_label" }
                    }
                }

                // Main Content Area
                ScrollView#content(gap: 20, style: Style.new().flex(1).h_full().p(28)) {
                    if active_tab == 0 {
                        // Hero Banner
                        VStack(gap: 8, style: hero_style) {
                            HStack(style: Style.new().justify("between").items("center")) {
                                Badge(style: Style.new().bg(Color.white().alpha(0.2)).color(Color.white())) { "100% NATIVE GRACE • ZERO JS VM" }
                                Badge(style: Style.new().bg(Color.black().alpha(0.25)).color(Color.white())) { "Renders: $rcount" }
                            }
                            Text(style: Style.new().font_size(30).bold().color(Color.white())) { "Hello, $nm!" }
                            Text(style: Style.new().font_size(13).color(Color.hex(0xe0e7ff))) { "Compiled directly to native LLVM machine code with GDK 4 / GSK on Linux, AppKit / WKWebView on macOS, and 110 KB WebAssembly + Browser DOM on Web." }
                        }

                        // Metric Grid (CSS Grid 3 columns)
                        Grid(cols: 3, gap: 14) {
                            @metric_card("Signal Counter", "$c", "Fine-grained reactive state", Color.hex(0x818cf8))
                            @metric_card("Slider Power", "$sv_int%", "Spring-interpolated progress", Color.hex(0x34d399))
                            @metric_card("Platform Shell", backend_name, wv_label, Color.hex(0xf472b6))
                        }

                        // Interactive Controls Panel
                        VStack(gap: 16, style: panel_style) {
                            Text(style: Style.new().font_size(17).semibold()) { "Interactive Controls & Native Inputs" }
                            HStack(gap: 12, style: Style.new().items("center")) {
                                Button#dec(style: btn_sec, on_click: || { let _ = count.add(-1) }) { "-1" }
                                Button#inc(style: btn_primary, on_click: || { let _ = count.add(1) }) { "+1 Increment" }
                                Button#reset(style: btn_sec, on_click: || { count.set(42); slider_val.set_f64(68.0); status_msg.set("Reset") }) { "Reset" }
                                Spacer
                                Button#copy(style: btn_sec, on_click: || {
                                    app.clipboard_set("Grace Studio count=$c")
                                    status_msg.set("Copied to clipboard!")
                                }) { "Copy Summary" }
                            }

                            HStack(gap: 24, style: Style.new().items("center")) {
                                VStack(gap: 6) {
                                    Text(style: muted_style) { "Live Native TextField (StrSignal)" }
                                    Input#name-input(
                                        value: nm,
                                        placeholder: "Enter title...",
                                        style: input_style,
                                        on_change: |v| { name_sig.set(v) },
                                        on_submit: |v| { status_msg.set(str.concat("Submitted: ", v)) }
                                    )
                                }
                                VStack(gap: 8, style: Style.new().flex(1)) {
                                    HStack(style: Style.new().justify("between").items("center")) {
                                        Text(style: muted_style) { "Animated Progress & Slider ($sv_int%)" }
                                        HStack(gap: 12, style: Style.new().items("center")) {
                                            Switch#spr-sw(checked: spr, on_toggle: |v| { spring_on.set_bool(v) })
                                            Checkbox#ag-cb(checked: ag, on_toggle: |v| { agree.set_bool(v) })
                                        }
                                    }
                                    Slider#power-slider(style: Style.new().w_full(), min: 0, max: 100, value: sv, on_slide: |v| { slider_val.set_f64(v) })
                                    Progress#power-bar(style: Style.new().w_full().color(Color.hex(0x6366f1)), value: sv, max: 100)
                                }
                            }
                        }
                    } else if active_tab == 1 {
                        // 2D Vector Canvas Tab
                        VStack(gap: 16, style: panel_style) {
                            HStack(style: Style.new().justify("between").items("center")) {
                                VStack(gap: 2) {
                                    Text(style: Style.new().font_size(20).bold()) { "High-DPI Native 2D Vector Canvas" }
                                    Text(style: muted_style) { "Rendered natively via Cairo/GSK (Linux) and CoreGraphics (macOS) with zero WebView overhead." }
                                }
                                Button(style: btn_primary.px(14), on_click: || { let _ = phase.add(5) }) { "Step Wave" }
                            }
                            Canvas#viz(style: canvas_style, on_draw: |ctx| {
                                let w = ctx.width()
                                let h = ctx.height()
                                ctx.clear(if dark { Color.hex(0x09090b) } else { Color.hex(0xf8fafc) })

                                // Subtle grid lines
                                let grid_col = if dark { Color.hex(0x1e2028) } else { Color.hex(0xe2e8f0) }
                                var gy: i64 = 1
                                while gy < 5 {
                                    let yy = (h / 5.0) * (gy as f64)
                                    ctx.line(20.0, yy, w - 20.0, yy, 1.0, grid_col)
                                    gy += 1
                                }

                                // 12 live gradient spectrum bars
                                let bar_from = Color.hex(0x6366f1)
                                let bar_to = Color.hex(0xec4899)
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
                                    ctx.fill_gradient_rect(bx, by, slot - 12.0, bh, 8.0, bar_from, bar_to, 180.0)
                                    bi += 1
                                }

                                // Smooth overlay polyline & glowing nodes
                                let emerald = Color.hex(0x34d399)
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
                                ctx.stroke_path(2.5, emerald)
                                bi = 0
                                while bi < nbars {
                                    let idx = ((bi * 2 + ph + 4) % 16) as f64
                                    let wave = if idx < 8.0 { idx / 8.0 } else { (16.0 - idx) / 8.0 }
                                    let px = 40.0 + (bi as f64) * slot + slot * 0.5
                                    let py = 72.0 + (1.0 - wave) * (h * 0.42)
                                    ctx.fill_circle(px, py, 4.5, emerald)
                                    bi += 1
                                }

                                let fg = if dark { Color.hex(0xe4e4e7) } else { Color.hex(0x18181b) }
                                ctx.fill_text(40.0, 22.0, "Grace Native Vector Pipeline • 60/120Hz", 14.0, fg)
                            })
                        }
                    } else {
                        // Embedded Native WebView Tab (with rounded corners + floating overlay badge!)
                        VStack(gap: 12, style: Style.new().flex(1)) {
                            HStack(style: Style.new().justify("between").items("center")) {
                                VStack(gap: 2) {
                                    Text(style: Style.new().font_size(20).bold()) { "Embedded Native WebView + Floating Overlay" }
                                    Text(style: muted_style) { "IPC Status: $last_wv" }
                                }
                                HStack(gap: 8) {
                                    Button(style: btn_sec, on_click: || {
                                        win.webview_load_html("browser", webview_demo_html(dark), "https://grace.local/")
                                    }) { "Local Bridge Demo" }
                                    Button(style: btn_primary.px(14), on_click: || {
                                        win.webview_eval_js("browser", "if(typeof sendPing==='function'){sendPing();}")
                                    }) { "Eval JS Ping" }
                                }
                            }
                            ZStack(style: wv_stage_style) {
                                WebView#browser(
                                    html: webview_demo_html(dark),
                                    style: Style.new().fill().radius(18),
                                    on_message: |m| { wv_msg.set(m); status_msg.set(m) }
                                )
                                // Floating native Grace badge composited cleanly ABOVE the WebView (zero airspace!)
                                HStack#wv-overlay(gap: 8, style: overlay_style) {
                                    Box(style: Style.new().size(8, 8).radius_full().bg(Color.hex(0x34d399)))
                                    Text(style: Style.new().font_size(11.5).semibold().color(Color.white())) { "Native Grace Overlay" }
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
