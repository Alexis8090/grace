// tests/native_ui_tests.grace — Deterministic End-to-End Tests for Grace Native UI (`std.ui`).
//
// Verifies immutable order-independent `Style` & packed `Color`, `.merge()`, dynamic runtime values,
// container `gap:` / `Grid(cols: ...)`, Flexbox/Grid/ZStack layout, built-in `.hover()`/`.dark()`/
// `.light()` overrides, fine-grained Signals + batching, keyed reconciliation, spring/easing
// animations, interactive controls, ScrollView, 2D Canvas, WebView IPC, keyboard events, timers,
// and JSON layout inspection — all running headlessly in milliseconds!

use std.str
use std.ui
use std.ui.{App, Window, Signal, StrSignal, Color, Style, UiCanvas, UiEvent}
use std.web.{UiNode}

test "immutable style composition, order independence, and dynamic values" {
    let dyn_w = Signal.from_f64(240.0)
    let dyn_hex = StrSignal.new("#6366f1")
    let app = App.new("StyleTest")
    let win = app.window("StyleTest", 800, 500)

    // Reusable immutable base style created once outside render()
    let base_box = Style.new().p(16).radius(12).bg(Color.hex(0x18181b))

    win.render(|| {
        let w = dyn_w.get_f64()
        let col = Color.parse(dyn_hex.get())
        // Order-independent box model: p() before bg() == bg() before p()
        let order_a = Style.new().size(180, 60).p(12).bg(col).radius(8)
        let order_b = Style.new().radius(8).bg(col).p(12).size(180, 60)
        // Immutable derivations from shared `base_box` + `.merge()`
        let left_card = base_box.w(w).h(80)
        let right_card = base_box.merge(Style.new().size(140, 80).bg(Color.rgb(52, 211, 153)))

        ui {
            VStack#root(gap: 12, style: Style.new().fill().p(20)) {
                HStack(gap: 16) {
                    Box#left(style: left_card) { Text { "Left" } }
                    Box#right(style: right_card) { Text { "Right" } }
                }
                HStack(gap: 10) {
                    Box#oa(style: order_a) { Text { "A" } }
                    Box#ob(style: order_b) { Text { "B" } }
                }
            }
        }
    })
    win.mount_headless()

    assert win.box_w("left") == 240.0
    assert win.box_h("left") == 80.0
    assert win.box_w("right") == 140.0
    assert win.box_x("right") == win.box_x("left") + 240.0 + 16.0
    assert win.box_w("oa") == win.box_w("ob")
    assert win.box_h("oa") == win.box_h("ob")
    assert win.box_y("oa") == win.box_y("left") + 80.0 + 12.0

    // Runtime arbitrary dynamic update (no static class list!)
    dyn_w.set_f64(317.5)
    dyn_hex.set("rgba(236, 72, 153, 0.8)")
    win.step(16)
    assert win.box_w("left") == 317.5
    assert win.box_w("right") == 140.0
}

test "flexbox, css grid, container gap, and zstack absolute layout geometry" {
    let app = App.new("LayoutTest")
    let win = app.window("LayoutTest", 1000, 600)
    win.render(|| {
        ui {
            HStack#root(style: Style.new().fill()) {
                VStack#sidebar(gap: 8, style: Style.new().w(200).h_full().p(16)) {
                    Text#s1 { "Sidebar" }
                }
                VStack#main(gap: 16, style: Style.new().flex(1).h_full().p(20)) {
                    Grid#cards(cols: 3, gap: 12) {
                        Box#c1(style: Style.new().h(80))
                        Box#c2(style: Style.new().h(80))
                        Box#c3(style: Style.new().h(80))
                        Box#c4(style: Style.new().h(100))
                    }
                    ZStack#stage(style: Style.new().flex(1).relative()) {
                        Box#base(style: Style.new().fill())
                        Box#badge(style: Style.new().absolute().top(12).right(16).size(120, 32).z_index(10))
                    }
                }
            }
        }
    })
    win.mount_headless()

    assert win.box_x("sidebar") == 0.0
    assert win.box_w("sidebar") == 200.0
    assert win.box_h("sidebar") == 600.0
    assert win.box_x("main") == 200.0
    assert win.box_w("main") == 800.0

    // 3-col grid inside main (800 - 2*20 padding = 760px; 3 cols + 2*12 gap => 736/3 = 245.33px)
    let cw = win.box_w("c1")
    assert cw > 244.0 && cw < 247.0
    assert win.box_x("c2") > win.box_x("c1") + 250.0
    assert win.box_x("c3") > win.box_x("c2") + 250.0
    assert win.box_y("c4") > win.box_y("c1") + 80.0
    assert win.box_h("c4") == 100.0

    // Absolute badge anchored to top-right of ZStack#stage
    let sx = win.box_x("stage")
    let sw = win.box_w("stage")
    let sy = win.box_y("stage")
    assert win.box_w("badge") == 120.0
    assert win.box_h("badge") == 32.0
    assert win.box_y("badge") == sy + 12.0
    assert win.box_x("badge") == sx + sw - 16.0 - 120.0

    let lj = win.layout_json()
    assert str.contains(lj, "\"id\":\"sidebar\"")
    assert str.contains(lj, "\"id\":\"badge\"")
}

test "fine-grained signals, batch coalescing, and button clicks" {
    let count = Signal.new(0)
    let label = StrSignal.new("Ready")
    let app = App.new("SignalTest")
    let win = app.window("SignalTest", 640, 400)

    win.render(|| {
        let c = count.get()
        let l = label.get()
        ui {
            VStack#root(gap: 16, style: Style.new().fill().p(24)) {
                Text#out { "$l: $c" }
                Button#inc(style: Style.new().size(140, 40), on_click: || {
                    let _ = count.add(1)
                    label.set("Clicked")
                }) { "Increment" }
            }
        }
    })
    win.mount_headless()
    assert win.render_count() == 1
    assert str.eq(win.node_text("out"), "Ready: 0")

    // Batch 4 mutations -> coalesced into a single re-render on next step!
    ui.batch(|| {
        count.set(1)
        count.set(2)
        count.set(3)
        label.set("Batched")
    })
    win.step(16)
    assert win.render_count() == 2
    assert str.eq(win.node_text("out"), "Batched: 3")

    // Real hit-tested click on #inc button
    assert win.click_id("inc")
    assert count.get() == 4
    assert str.eq(win.node_text("out"), "Clicked: 4")
}

test "interactive switch, checkbox, slider, input, spring animations, and scrollview" {
    let on = Signal.from_bool(false)
    let agreed = Signal.from_bool(false)
    let vol = Signal.from_f64(25.0)
    let query = StrSignal.new("")
    let submitted = StrSignal.new("")

    let app = App.new("ControlsTest")
    let win = app.window("ControlsTest", 800, 500)
    let row_style = Style.new().w_full().h(48).radius(10).bg(Color.hex(0x27272a))
    win.render(|| {
        let is_on = on.get_bool()
        let is_ag = agreed.get_bool()
        let v = vol.get_f64()
        let q = query.get()
        ui {
            VStack#root(gap: 12, style: Style.new().fill().p(16)) {
                HStack(gap: 16, style: Style.new().items("center")) {
                    Switch#sw(checked: is_on, on_toggle: |c| { on.set_bool(c) })
                    Checkbox#cb(checked: is_ag, on_toggle: |c| { agreed.set_bool(c) })
                    Slider#sl(style: Style.new().w(200), min: 0, max: 100, value: v, on_slide: |nv| { vol.set_f64(nv) })
                }
                Input#search(style: Style.new().w(300), value: q, placeholder: "Search...",
                    on_change: |s| { query.set(s) },
                    on_submit: |s| { submitted.set(s) }
                )
                ScrollView#list(gap: 8, style: Style.new().flex(1).p(8)) {
                    for i in 0..20 {
                        Box(key: "row-$i", style: row_style) {
                            Text { "Item $i" }
                        }
                    }
                }
            }
        }
    })
    win.mount_headless()

    // Toggle switch -> flips bool and starts spring animation!
    assert !on.get_bool()
    assert win.click_id("sw")
    assert on.get_bool()
    assert win.active_animations() > 0

    // Advance spring animation frames until settled
    let _ = app.run_frames(60, 16)
    assert win.active_animations() == 0

    // Toggle checkbox
    assert win.click_id("cb")
    assert agreed.get_bool()

    // Click near 75% of slider width
    let sx = win.box_x("sl")
    let sy = win.box_y("sl") + win.box_h("sl") * 0.5
    let sw_w = win.box_w("sl")
    assert win.click_at(sx + sw_w * 0.75, sy)
    assert vol.get_f64() > 65.0 && vol.get_f64() < 85.0

    // Input typing + submit
    assert win.type_into("search", "grace ui")
    assert str.eq(query.get(), "grace ui")
    assert win.submit_id("search")
    assert str.eq(submitted.get(), "grace ui")

    // ScrollView preserves scroll position across re-renders
    let lx = win.box_x("list") + 20.0
    let ly = win.box_y("list") + 20.0
    win.scroll_at(lx, ly, 0.0, 140.0)
    assert str.contains(win.layout_json(), "\"scroll_y\":140.00")
    query.set("still scrolled")
    win.step(16)
    assert str.contains(win.layout_json(), "\"scroll_y\":140.00")
}

test "webview bidirectional ipc, canvas with typed colors, keyboard shortcuts, and timers" {
    let last_msg = StrSignal.new("")
    let last_key = StrSignal.new("")
    let ticks = Signal.new(0)
    let draws = Signal.new(0)

    let app = App.new("BridgeTest")
    let win = app.window("BridgeTest", 800, 600)
    win.on_key(|ev| {
        if ev.ctrl() {
            last_key.set(str.concat("ctrl+", ev.key()))
        } else {
            last_key.set(ev.key())
        }
    })
    let tid = app.on_interval(20, || { let _ = ticks.add(1) })

    win.render(|| {
        ui {
            VStack#root(gap: 12, style: Style.new().fill().p(16)) {
                WebView#wv(
                    url: "https://grace.egoist.dev",
                    style: Style.new().flex(1).radius(14),
                    on_message: |m| { last_msg.set(m) }
                )
                Canvas#cv(style: Style.new().h(120), on_draw: |ctx| {
                    let _ = draws.add(1)
                    ctx.clear(Color.hex(0x09090b))
                    ctx.fill_rounded_rect(8.0, 8.0, 100.0, 40.0, 8.0, Color.hex(0x6366f1))
                    ctx.fill_circle(160.0, 40.0, 20.0, Color.rgba(236, 72, 153, 0.9))
                    ctx.fill_text(16.0, 60.0, "Grace Canvas", 14.0, Color.white())
                })
            }
        }
    })
    win.mount_headless()

    // WebView URL + JS->Grace IPC
    assert str.eq(win.node_prop("wv", "url"), "https://grace.egoist.dev")
    assert win.send_webview_msg("wv", "ping:42")
    assert str.eq(last_msg.get(), "ping:42")

    // Keyboard shortcut with modifier
    win.press_key("k", ui.MOD_CTRL)
    assert str.eq(last_key.get(), "ctrl+k")

    // Timers + cancel_timer in deterministic frame runner
    let _ = app.run_frames(5, 20)
    assert ticks.get() == 5
    app.cancel_timer(tid)
    let _ = app.run_frames(5, 20)
    assert ticks.get() == 5

    assert str.len(ui.backend()) > 0
    let _ = draws.get()
}

test "hover/dark/light style overrides, textarea, and keyed reconciliation" {
    let hovered = Signal.from_bool(false)
    let reversed = Signal.from_bool(false)
    let notes = StrSignal.new("initial")

    let app = App.new("StateTest")
    let win = app.window("StateTest", 720, 480)
    win.set_theme("dark")

    let root_st = Style.new()
        .fill().p(16).bg(Color.hex(0xfafafa))
        .dark(Style.new().bg(Color.hex(0x09090b)))

    let hover_btn_st = Style.new()
        .size(160, 40).radius(10)
        .bg(Color.hex(0xe4e4e7)).transition(150)
        .hover(Style.new().bg(Color.hex(0x4f46e5)).scale(1.04))
        .dark(Style.new().bg(Color.hex(0x27272a)).hover(Style.new().bg(Color.hex(0x6366f1)).scale(1.05)))

    win.render(|| {
        let rev = reversed.get_bool()
        let txt = notes.get()
        ui {
            VStack#root(gap: 12, style: root_st) {
                HStack(gap: 12, style: Style.new().items("center")) {
                    Button#hover-btn(
                        style: hover_btn_st,
                        on_hover: |h| { hovered.set_bool(h) }
                    ) { "Hover Me" }
                    Badge#pill(style: Style.new().bg(Color.hex(0x4f46e5)).color(Color.white())) { "v1" }
                }
                TextArea#notes(value: txt, style: Style.new().h(90), on_change: |v| { notes.set(v) })
                VStack#keyed(gap: 8) {
                    if !rev {
                        Box#k1(key: "alpha", style: Style.new().h(30)) { Text { "Alpha" } }
                        Box#k2(key: "beta", style: Style.new().h(30)) { Text { "Beta" } }
                    } else {
                        Box#k2(key: "beta", style: Style.new().h(30)) { Text { "Beta" } }
                        Box#k1(key: "alpha", style: Style.new().h(30)) { Text { "Alpha" } }
                    }
                }
            }
        }
    })
    win.mount_headless()

    assert win.is_dark()
    assert !hovered.get_bool()
    let hx = win.box_x("hover-btn") + win.box_w("hover-btn") * 0.5
    let hy = win.box_y("hover-btn") + win.box_h("hover-btn") * 0.5
    win.hover_at(hx, hy)
    assert hovered.get_bool()
    assert win.active_animations() > 0
    let _ = app.run_frames(20, 16)
    assert win.active_animations() == 0
    assert str.contains(win.layout_json(), "\"scale\":1.050")
    win.hover_at(1.0, 1.0)
    assert !hovered.get_bool()

    // Live theme switching dark -> light -> dark
    win.set_theme("light")
    assert !win.is_dark()
    win.set_theme("dark")
    assert win.is_dark()

    // TextArea typing
    assert win.type_into("notes", "line 1\nline 2")
    assert str.eq(notes.get(), "line 1\nline 2")
    assert str.eq(win.node_text("notes"), "line 1\nline 2")

    // Keyed reorder swaps vertical positions cleanly
    let y1_before = win.box_y("k1")
    let y2_before = win.box_y("k2")
    assert y1_before < y2_before
    reversed.set_bool(true)
    win.step(16)
    assert win.box_y("k2") < win.box_y("k1")
}
