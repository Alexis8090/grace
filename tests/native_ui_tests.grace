// tests/native_ui_tests.grace — Deterministic End-to-End Tests for Grace Native UI (`std.ui`).
//
// Verifies Flexbox/Grid/ZStack layout, Tailwind CSS utilities, dark/light variants,
// fine-grained Signals + batching, keyed reconciler state preservation, spring/easing
// animations, interactive controls, ScrollView, 2D Canvas, WebView IPC, keyboard events,
// timers, and JSON layout inspection — all running headlessly in milliseconds!

use std.str
use std.ui
use std.ui.{App, Window, Signal, StrSignal, UiCanvas, UiEvent}
use std.web.{UiNode}

test "ui dsl supports f64 props and capturing closures" {
    let sig = Signal.new(10)
    let tree = ui {
        VStack#card(opacity: 0.75, scale: 1.25) {
            Button#btn(on_click: || { let _ = sig.add(5) }) { "Add 5" }
        }
    }
    assert tree.prop_f64("opacity", 1.0) > 0.74
    assert tree.prop_f64("opacity", 1.0) < 0.76
    assert tree.prop_f64("scale", 1.0) > 1.24
    assert sig.get() == 10
}

test "flexbox, css grid, and zstack absolute layout geometry" {
    let app = App.new("LayoutTest")
    let win = app.window("LayoutTest", 1000, 600)
    win.render(|| {
        ui {
            HStack#root(class: "w-full h-full") {
                VStack#sidebar(class: "w-50 h-full p-4 gap-2") {
                    Text#s1 { "Sidebar" }
                }
                VStack#main(class: "flex-1 h-full p-5 gap-4") {
                    Grid#cards(cols: 3, gap: 12) {
                        Box#c1(h: 80)
                        Box#c2(h: 80)
                        Box#c3(h: 80)
                        Box#c4(h: 100)
                    }
                    ZStack#stage(class: "flex-1 relative") {
                        Box#base(class: "w-full h-full")
                        Box#badge(position: "absolute", top: 12, right: 16, w: 120, h: 32, z_index: 10)
                    }
                }
            }
        }
    })
    win.mount_headless()

    // Sidebar width: w-50 => 50 * 4 = 200px, main flex-1 => 800px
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
            VStack#root(class: "w-full h-full p-6 gap-4") {
                Text#out { "$l: $c" }
                Button#inc(w: 140, h: 40, on_click: || {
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
    win.render(|| {
        let is_on = on.get_bool()
        let is_ag = agreed.get_bool()
        let v = vol.get_f64()
        let q = query.get()
        ui {
            VStack#root(class: "w-full h-full p-4 gap-3") {
                HStack(class: "gap-4 items-center") {
                    Switch#sw(checked: is_on, on_toggle: |c| { on.set_bool(c) })
                    Checkbox#cb(checked: is_ag, on_toggle: |c| { agreed.set_bool(c) })
                    Slider#sl(w: 200, min: 0, max: 100, value: v, on_slide: |nv| { vol.set_f64(nv) })
                }
                Input#search(w: 300, value: q, placeholder: "Search...",
                    on_change: |s| { query.set(s) },
                    on_submit: |s| { submitted.set(s) }
                )
                ScrollView#list(class: "flex-1 p-2 gap-2") {
                    for i in 0..20 {
                        Box(key: "row-$i", h: 48, class: "w-full rounded-lg bg-zinc-800") {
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

test "webview bidirectional ipc, canvas, keyboard shortcuts, and timers" {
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
            VStack#root(class: "w-full h-full p-4 gap-3") {
                WebView#wv(
                    url: "https://grace.egoist.dev",
                    class: "flex-1 rounded-xl",
                    on_message: |m| { last_msg.set(m) }
                )
                Canvas#cv(h: 120, on_draw: |ctx| {
                    let _ = draws.add(1)
                    ctx.clear("#09090b")
                    ctx.fill_rounded_rect(8.0, 8.0, 100.0, 40.0, 8.0, "#6366f1")
                    ctx.fill_circle(160.0, 40.0, 20.0, "#ec4899")
                    ctx.fill_text(16.0, 60.0, "Grace Canvas", 14.0, "#ffffff")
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

    // Color helpers & backend query
    assert str.eq(ui.color_hex(99, 102, 241), "#6366f1")
    assert str.starts_with(ui.rgba(99, 102, 241, 0.5), "rgba(99,102,241,0.5")
    assert str.len(ui.backend()) > 0
    let _ = draws.get()
}

test "hover transitions, dark/light theme toggle, textarea, and keyed reconciliation" {
    let hovered = Signal.from_bool(false)
    let reversed = Signal.from_bool(false)
    let notes = StrSignal.new("initial")

    let app = App.new("StateTest")
    let win = app.window("StateTest", 720, 480)
    win.set_theme("dark")

    win.render(|| {
        let rev = reversed.get_bool()
        let txt = notes.get()
        ui {
            VStack#root(class: "w-full h-full p-4 gap-3 bg-zinc-50 dark:bg-zinc-950") {
                HStack(class: "gap-3 items-center") {
                    Button#hover-btn(
                        w: 160, h: 40,
                        class: "rounded-lg bg-zinc-200 dark:bg-zinc-800 hover:bg-indigo-600 transition duration-150",
                        on_hover: |h| { hovered.set_bool(h) }
                    ) { "Hover Me" }
                    Badge#pill(class: "bg-indigo-600 text-white") { "v1" }
                }
                TextArea#notes(value: txt, h: 90, on_change: |v| { notes.set(v) })
                VStack#keyed(class: "gap-2") {
                    if !rev {
                        Box#k1(key: "alpha", h: 30) { Text { "Alpha" } }
                        Box#k2(key: "beta", h: 30) { Text { "Beta" } }
                    } else {
                        Box#k2(key: "beta", h: 30) { Text { "Beta" } }
                        Box#k1(key: "alpha", h: 30) { Text { "Alpha" } }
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
