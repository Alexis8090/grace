// site/app.grace — Official Grace Language Website (Native & Web UI Edition)
//
// Built 100% in pure Grace using `std.ui` (`ui { ... }` DSL, order-independent `Style` & `Color`,
// reactive `Signal` & `StrSignal`, 2D HiDPI `Canvas`, and embedded `WebView`).
//
// Runs identically from ONE codebase on:
//   - Web browser (`--target web`):   grace run site/app.grace --target web --port 3000
//   - Static site bundle:             grace web build site -o site/dist
//   - Linux Desktop (GDK 4 / GTK 4):  grace run site/app.grace
//   - macOS Desktop (AppKit):         grace run site/app.grace

use std.str
use std.sys
use std.web
use std.web.{UiNode}
use std.ui
use std.ui.{App, Window, Signal, StrSignal, Color, Style, UiCanvas, UiEvent}

// ── Monumental Swiss Minimalist Palette ────────────────────────────────────

fn c_bg()      -> Color { Color.hex(0x050505) }
fn c_surface() -> Color { Color.hex(0x0d0d0d) }
fn c_subtle()  -> Color { Color.hex(0x141414) }
fn c_track()   -> Color { Color.hex(0x171717) }
fn c_ink()     -> Color { Color.hex(0xf5f3ee) }
fn c_ink2()    -> Color { Color.hex(0xd4d1c9) }
fn c_ink3()    -> Color { Color.hex(0x8c8982) }
fn c_line()    -> Color { Color.hex(0x222222) }
fn c_line2()   -> Color { Color.hex(0x3a3a3a) }
fn c_accent()  -> Color { Color.hex(0xff3b1f) }
fn c_ok()      -> Color { Color.hex(0x00e599) }
fn c_muted_bar() -> Color { Color.hex(0x6e6c66) }

// ── Embedded Documentation & Specification Content ─────────────────────────

const DOC_COUNT: i64 = 15

fn doc_slug(idx: i64) -> str {
    if idx == 0  { return "index" }
    if idx == 1  { return "tour" }
    if idx == 2  { return "comptime" }
    if idx == 3  { return "ownership" }
    if idx == 4  { return "verification" }
    if idx == 5  { return "effects" }
    if idx == 6  { return "systems" }
    if idx == 7  { return "guide-native-ui" }
    if idx == 8  { return "guide-packages" }
    if idx == 9  { return "guide-data" }
    if idx == 10 { return "guide-cli" }
    if idx == 11 { return "guide-http" }
    if idx == 12 { return "guide-web-ui" }
    if idx == 13 { return "guide-testing" }
    "guide-build"
}

fn doc_label(idx: i64) -> str {
    if idx == 0  { return "Overview & Install" }
    if idx == 1  { return "Language Tour" }
    if idx == 2  { return "Comptime & Metaprogramming" }
    if idx == 3  { return "Ownership, Borrows & Arenas" }
    if idx == 4  { return "Static Verification & DBM" }
    if idx == 5  { return "Effects & Concurrency" }
    if idx == 6  { return "Tail Calls, Traits & FFI" }
    if idx == 7  { return "Native & Web UI (std.ui)" }
    if idx == 8  { return "Packages & Dependencies" }
    if idx == 9  { return "JSON, TOML, YAML & SIMD" }
    if idx == 10 { return "Building CLI Tools" }
    if idx == 11 { return "HTTP/1.1, JSON & Clients" }
    if idx == 12 { return "HTML / UI DSL & Islands" }
    if idx == 13 { return "Testing, Tooling & Docs" }
    "Builds, Cache & Cross-Compile"
}

fn doc_group(idx: i64) -> str {
    if idx <= 1 { return "start" }
    if idx <= 6 { return "feature" }
    "guide"
}

fn doc_kicker(idx: i64) -> str {
    if idx == 0  { return "GETTING STARTED" }
    if idx == 1  { return "LANGUAGE TOUR" }
    if idx == 2  { return "CORE · COMPTIME" }
    if idx == 3  { return "CORE · MEMORY & BORROWS" }
    if idx == 4  { return "CORE · STATIC PROOFS" }
    if idx == 5  { return "CORE · EFFECTS & ASYNC" }
    if idx == 6  { return "CORE · SYSTEMS & WASM" }
    if idx == 7  { return "GUIDE · NATIVE & WEB UI" }
    if idx == 8  { return "GUIDE · PACKAGES" }
    if idx == 9  { return "GUIDE · DATA & SIMD" }
    if idx == 10 { return "GUIDE · CLI TOOLS" }
    if idx == 11 { return "GUIDE · HTTP & JSON" }
    if idx == 12 { return "GUIDE · WEB & UI DSL" }
    if idx == 13 { return "GUIDE · TOOLING & DOCS" }
    "GUIDE · BUILD & CROSS"
}

fn doc_md(idx: i64) -> str {
    if idx == 0  { return include_str("docs/index.md") }
    if idx == 1  { return include_str("docs/tour.md") }
    if idx == 2  { return include_str("docs/comptime.md") }
    if idx == 3  { return include_str("docs/ownership.md") }
    if idx == 4  { return include_str("docs/verification.md") }
    if idx == 5  { return include_str("docs/effects.md") }
    if idx == 6  { return include_str("docs/systems.md") }
    if idx == 7  { return include_str("docs/guide-native-ui.md") }
    if idx == 8  { return include_str("docs/guide-packages.md") }
    if idx == 9  { return include_str("docs/guide-data.md") }
    if idx == 10 { return include_str("docs/guide-cli.md") }
    if idx == 11 { return include_str("docs/guide-http.md") }
    if idx == 12 { return include_str("docs/guide-web-ui.md") }
    if idx == 13 { return include_str("docs/guide-testing.md") }
    include_str("docs/guide-build.md")
}

fn find_doc_index(slug: str) -> i64 {
    var i: i64 = 0
    while i < DOC_COUNT {
        if str.eq(doc_slug(i), slug) { return i }
        i += 1
    }
    -1
}

fn spec_md(tab: i64) -> str {
    if tab == 0 { return include_str("DESIGN.md") }
    if tab == 1 { return include_str("GRACE.md") }
    include_str("STDLIB.md")
}

fn wrap_editorial_html(kicker: str, md: str) -> str {
    let body_html = web.markdown_to_html(md)
    let css = ":root{color-scheme:dark}*,*::before,*::after{box-sizing:border-box}::-webkit-scrollbar{width:8px;height:8px}::-webkit-scrollbar-track{background:#050505}::-webkit-scrollbar-thumb{background:#2b2b2b;border-radius:9999px}::-webkit-scrollbar-thumb:hover{background:#444}html,body{margin:0;padding:0;background:#050505;color:#d4d1c9;font-family:-apple-system,BlinkMacSystemFont,'Inter','Segoe UI',sans-serif;font-size:15.5px;line-height:1.72;-webkit-font-smoothing:antialiased}article{max-width:840px;margin:0 auto;padding:36px 44px 88px}.kicker{font-family:'JetBrains Mono',ui-monospace,SFMono-Regular,Menlo,monospace;font-size:11.5px;letter-spacing:.12em;text-transform:uppercase;color:#8c8982;margin:0 0 18px}.kicker span{color:#ff3b1f;margin:0 8px}h1,h2,h3,h4{color:#f5f3ee;font-weight:800;letter-spacing:-.025em;line-height:1.18}h1{font-size:40px;margin:0 0 22px;padding-bottom:18px;border-bottom:1px solid #222}h2{font-size:25px;margin:46px 0 14px;padding-top:20px;border-top:1px solid #1b1b1b}h3{font-size:18px;margin:28px 0 10px}p{margin:0 0 16px}a{color:#f5f3ee;text-decoration:underline;text-decoration-color:#ff3b1f;text-underline-offset:3px}a:hover{color:#ff3b1f}strong{color:#f5f3ee;font-weight:700}ul,ol{margin:0 0 18px;padding-left:22px}li{margin:6px 0}blockquote{margin:20px 0;padding:12px 18px;border-left:2px solid #ff3b1f;background:#0d0d0d;color:#d4d1c9}code{font-family:'JetBrains Mono',ui-monospace,SFMono-Regular,Menlo,monospace;font-size:13px;background:#121212;color:#f5f3ee;padding:2px 6px;border:1px solid #222;border-radius:3px}pre{position:relative;margin:18px 0 22px;padding:18px 20px;background:#0b0b0b;border:1px solid #222;overflow-x:auto;line-height:1.58}pre code{background:transparent;border:0;padding:0;font-size:13px;color:#e8e5de}.copy-btn{position:absolute;top:10px;right:10px;background:#151515;color:#8c8982;border:1px solid #2a2a2a;font-family:'JetBrains Mono',monospace;font-size:11px;padding:3px 9px;cursor:pointer;text-transform:uppercase;letter-spacing:.06em}.copy-btn:hover{color:#f5f3ee;border-color:#ff3b1f}.copy-btn.ok{color:#00e599;border-color:#00e599}table{width:100%;border-collapse:collapse;margin:20px 0 24px;font-size:14px}th,td{text-align:left;padding:10px 12px;border-bottom:1px solid #222;vertical-align:top}th{color:#8c8982;font-family:'JetBrains Mono',monospace;font-size:11.5px;text-transform:uppercase;letter-spacing:.08em;border-bottom:1px solid #3a3a3a}hr{border:0;border-top:1px solid #222;margin:32px 0}"
    let js = "document.querySelectorAll('pre').forEach(p=>{const c=p.querySelector('code');if(!c)return;const b=document.createElement('button');b.type='button';b.className='copy-btn';b.textContent='copy';b.onclick=()=>{const t=c.textContent||'';if(window.grace)window.grace.postMessage('copy:'+t);if(navigator.clipboard)navigator.clipboard.writeText(t).catch(()=>{});b.textContent='copied';b.classList.add('ok');setTimeout(()=>{b.textContent='copy';b.classList.remove('ok');},1100);};p.appendChild(b);});document.addEventListener('click',e=>{const a=e.target&&e.target.closest?e.target.closest('a'):null;if(!a)return;const h=a.getAttribute('href')||'';if(!h||h.startsWith('#'))return;if(h.startsWith('http://')||h.startsWith('https://')){e.preventDefault();if(window.grace)window.grace.postMessage('open:'+h);return;}e.preventDefault();if(window.grace)window.grace.postMessage('nav:'+h);});"
    var sb = StringBuilder.with_capacity(body_html.len() + 2600)
    sb.push_str("<!DOCTYPE html><html><head><meta charset=\"utf-8\"><style>")
    sb.push_str(css)
    sb.push_str("</style></head><body><article><div class=\"kicker\">GRACE<span>/</span>")
    sb.push_str(kicker)
    sb.push_str("</div>")
    sb.push_str(body_html)
    sb.push_str("</article><script>")
    sb.push_str(js)
    sb.push_str("</script></body></html>")
    sb.finish()
}

// ── Reusable Swiss Minimalist Components ───────────────────────────────────

fn nav_item(id: str, label: str, active: bool, on_press: fn()) -> UiNode {
    let base = Style.new().px(10).py(6).radius(0).font_size(13.5).medium().cursor_pointer()
    let st = if active {
        base.color(c_ink()).border_b(2, c_accent())
    } else {
        base.color(c_ink3()).hover(Style.new().color(c_ink()))
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn tab_pill(id: str, label: str, active: bool, on_press: fn()) -> UiNode {
    let base = Style.new().px(14).py(7).radius(0).mono().font_size(12.5).medium().cursor_pointer()
    let st = if active {
        base.bg(c_ink()).color(c_bg()).border(1, c_ink())
    } else {
        base.bg(Color.transparent()).color(c_ink3()).border(1, c_line())
            .hover(Style.new().color(c_ink()).border_color(c_line2()))
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn cap_pill(id: str, label: str, active: bool, on_press: fn()) -> UiNode {
    let base = Style.new().px(14).py(7).radius(0).mono().font_size(12.5).semibold().cursor_pointer()
    let st = if active {
        base.bg(c_ok().alpha(0.14)).color(c_ok()).border(1, c_ok())
    } else {
        base.bg(c_surface()).color(c_ink3()).border(1, c_line())
            .hover(Style.new().color(c_ink()).border_color(c_line2()))
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn action_btn(id: str, label: str, primary: bool, on_press: fn()) -> UiNode {
    let base = Style.new().px(14).py(7).radius(0).mono().font_size(12.5).semibold().cursor_pointer()
    let st = if primary {
        base.bg(c_accent()).color(c_bg()).border(1, c_accent())
            .hover(Style.new().bg(Color.hex(0xff5238)))
    } else {
        base.bg(c_surface()).color(c_ink2()).border(1, c_line2())
            .hover(Style.new().color(c_ink()).border_color(c_ink()))
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn metric_cell(val: str, desc: str, border_l: bool) -> UiNode {
    let base = Style.new().py(22).px(20)
    let st = if border_l { base.border_l(1, c_line()) } else { base.pl(0) }
    ui {
        VStack(gap: 8, style: st) {
            Text(style: Style.new().font_size(36).bold().color(c_ink())) { { val } }
            Text(style: Style.new().font_size(13).color(c_ink3())) { { desc } }
        }
    }
}

fn band_head(num: str, kicker: str, title: str, lead: str, sub: str) -> UiNode {
    ui {
        VStack(gap: 16, style: Style.new().w_full().pt(64).border_t(1, c_line())) {
            HStack(gap: 8, style: Style.new().items("center")) {
                Text(style: Style.new().mono().font_size(12).color(c_ink3())) { { num } }
                Text(style: Style.new().mono().font_size(12).color(c_accent())) { "/" }
                Text(style: Style.new().mono().font_size(12).color(c_ink3())) { { kicker } }
            }
            HStack(gap: 36, style: Style.new().w_full().items("end").justify("between")) {
                HStack(gap: 0, style: Style.new().items("end").shrink(0)) {
                    Text(style: Style.new().font_size(58).bold().color(c_ink())) { { title } }
                    Text(style: Style.new().font_size(58).bold().color(c_accent())) { "." }
                }
                VStack(gap: 8, style: Style.new().flex(1).max_w(640)) {
                    Text(style: Style.new().font_size(18).medium().color(c_ink())) { { lead } }
                    Text(style: Style.new().mono().font_size(12.5).color(c_ink3())) { { sub } }
                }
            }
        }
    }
}

fn bench_row(name: str, pct: f64, gain: str, g_val: str, b_val: str, kind: i64) -> UiNode {
    let bar_col = if kind == 2 { c_ok() } else if kind == 0 { c_muted_bar() } else { c_accent() }
    let gain_col = if kind == 2 { c_ok() } else if kind == 1 { c_accent() } else { c_ink3() }
    ui {
        HStack(gap: 14, style: Style.new().w_full().py(13).items("center").border_b(1, Color.hex(0x1a1a1a))) {
            Text(style: Style.new().w(128).shrink(0).mono().font_size(15).medium().color(c_ink())) { { name } }
            HStack(gap: 0, style: Style.new().flex(1).items("center")) {
                Progress(
                    style: Style.new().flex(1).h(12).radius(0).bg(c_track()).color(bar_col),
                    value: pct,
                    max: 1000.0
                )
                Box(style: Style.new().w(2).h(20).bg(Color.hex(0x4a4a4a)).shrink(0)) {}
            }
            Text(style: Style.new().w(84).shrink(0).mono().font_size(15.5).bold().color(gain_col).text_align("right")) { { gain } }
            Text(style: Style.new().w(104).shrink(0).mono().font_size(13.5).color(c_ink()).text_align("right")) { { g_val } }
            Text(style: Style.new().w(104).shrink(0).mono().font_size(13.5).color(c_ink3()).text_align("right")) { { b_val } }
        }
    }
}

fn cta_row(id: str, label: str, desc: str, arrow: str, on_press: fn()) -> UiNode {
    let st = Style.new()
        .w_full().py(20).px(4).radius(0)
        .border_b(1, c_line())
        .justify("between").items("center")
        .cursor_pointer()
        .hover(Style.new().bg(Color.hex(0x0b0b0b)).border_color(c_accent()))
    ui {
        Button(id: id, style: st, on_click: on_press) {
            HStack(gap: 20, style: Style.new().w_full().items("center").justify("between")) {
                Text(style: Style.new().w(260).shrink(0).font_size(18).bold().color(c_ink())) { { label } }
                Text(style: Style.new().flex(1).font_size(14).color(c_ink3())) { { desc } }
                Text(style: Style.new().mono().font_size(20).color(c_accent()).shrink(0)) { { arrow } }
            }
        }
    }
}

fn audit_card(title: str, body: str) -> UiNode {
    ui {
        VStack(gap: 10, style: Style.new().p(22).bg(c_surface()).border(1, c_line())) {
            Text(style: Style.new().font_size(16).bold().color(c_ink())) { { title } }
            Text(style: Style.new().font_size(13.5).color(c_ink2())) { { body } }
        }
    }
}

fn stdlib_card(name: str, cat: str, desc: str, exports: str) -> UiNode {
    ui {
        VStack(gap: 10, style: Style.new().p(20).bg(c_surface()).border(1, c_line())) {
            HStack(gap: 10, style: Style.new().w_full().justify("between").items("center")) {
                Text(style: Style.new().mono().font_size(16).bold().color(c_ink()).truncate()) { { name } }
                Text(style: Style.new().mono().font_size(11).color(c_accent()).px(8).py(2).border(1, c_line2()).shrink(0)) { { cat } }
            }
            Text(style: Style.new().font_size(13.5).color(c_ink2())) { { desc } }
            Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { { exports } }
        }
    }
}

fn native_markdown_reader(kicker: str, md: str) -> UiNode {
    let lines = str.lines(md)
    let n = lines.len()
    let cap_n = if n > 140 { 140 } else { n }
    ui {
        ScrollView#md-fallback(style: Style.new().flex(1).w_full().bg(c_bg()).items("center")) {
            VStack(gap: 8, style: Style.new().w_full().max_w(860).px(40).py(32)) {
                HStack(gap: 8) {
                    Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "GRACE" }
                    Text(style: Style.new().mono().font_size(11.5).color(c_accent())) { "/" }
                    Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { { kicker } }
                }
                for li in 0..cap_n {
                    let raw = lines.get(li)
                    let tr = str.trim(raw)
                    if str.starts_with(tr, "# ") {
                        Text(style: Style.new().pt(8).pb(10).font_size(34).bold().color(c_ink()).border_b(1, c_line())) {
                            { str.slice(tr, 2, tr.len()) }
                        }
                    } else if str.starts_with(tr, "## ") {
                        Text(style: Style.new().pt(18).pb(4).font_size(22).bold().color(c_ink())) {
                            { str.slice(tr, 3, tr.len()) }
                        }
                    } else if str.starts_with(tr, "### ") {
                        Text(style: Style.new().pt(12).font_size(17).semibold().color(c_ink())) {
                            { str.slice(tr, 4, tr.len()) }
                        }
                    } else if str.starts_with(tr, "```") {
                        Box(style: Style.new().w_full().h(1).bg(c_line())) {}
                    } else if str.starts_with(tr, "> ") {
                        Box(style: Style.new().w_full().px(14).py(8).bg(c_surface()).border_l(2, c_accent())) {
                            Text(style: Style.new().font_size(14).color(c_ink2())) { { str.slice(tr, 2, tr.len()) } }
                        }
                    } else if str.starts_with(raw, "    ") || str.starts_with(tr, "let ") || str.starts_with(tr, "fn ") || str.starts_with(tr, "pub ") || str.starts_with(tr, "use ") {
                        Text(style: Style.new().w_full().px(14).py(3).bg(c_surface()).mono().font_size(12.5).color(c_ink2())) { { raw } }
                    } else if tr.len() > 0 {
                        Text(style: Style.new().font_size(14.5).color(c_ink2())) { { raw } }
                    }
                }
            }
        }
    }
}

// ── Command & Code Tour Strings ────────────────────────────────────────────

fn cmd_for_tab(idx: i64) -> str {
    if idx == 0 { return "mise use -g github:egoist/grace && grace new app && grace run" }
    if idx == 1 { return "grace run site/app.grace --target web --port 3000" }
    if idx == 2 { return "grace build app.grace --supercompile -o app && ls -la app" }
    "grace check --json && grace test tests/compiler_tests.grace"
}

fn tour_code(idx: i64) -> str {
    if idx == 0 {
        return "impl Reader {\n    // modular split borrow: only locks `pos`, keeping `src` readable\n    pub fn advance(self.{mut pos}, n: i64) {\n        self.pos += n\n    }\n}\n\npub fn run(depth: i64) -> i64 {\n    with Arena.new() {\n        check(make_tree(depth)) // 3-instr bump, O(1) reclaim\n    }\n}"
    }
    if idx == 1 {
        return "comptime fn factorial(n: i64) -> i64 {\n    if n <= 1 { return 1 }\n    n * factorial(n - 1)\n}\n\n// Embedded into .rodata at compile time (SHA-256 tracked in .gmeta)\npub const SCHEMA: str = include_str(\"package.grace\")\n\npub fn main() -> i64 {\n    let f5 = comptime factorial(5)\n    // Compile-time checked regex (`invalid_regex`) & SQL (`sql_injection`)\n    let slug = re\"^[a-z0-9]+(-[a-z0-9]+)*$$\"\n    let stmt = sql\"SELECT id FROM users WHERE role = $$1\"\n    assert f5 == 120 && slug.len() > 0 && stmt.len() > 0\n    0\n}"
    }
    if idx == 2 {
        return "use std.toml.{TomlDoc}\nuse std.yaml.{YamlDoc}\n\n// DBM proves `0 <= idx < v.len()` statically -> zero bounds check in LLVM IR\nfn safe_at(v: Vec[i64], idx: i64) -> i64\n    requires idx >= 0 && idx < v.len()\n{\n    v[idx]\n}\n\npub fn main() -> i64 {\n    let cfg = TomlDoc.parse(\"[db]\\nport = 5432\\n\")      // 1.55 GB/s zero-copy SIMD\n    let yml = YamlDoc.parse(\"service:\\n  name: api\\n\")  // 1.21 GB/s zero-copy SIMD\n    assert cfg.get_path_i64(\"db.port\") == 5432 && yml.get_path(\"service.name\") == \"api\"\n    0\n}"
    }
    if idx == 3 {
        return "pub fn main() -> i64 {\n    let winner = with task.deterministic(42) {\n        task.race(\n            || { task.sleep(10.ms); 100 },\n            || { task.sleep(2.ms);  200 },\n        )\n    }\n    assert winner == 200  // compiled native: 1.5 ms for 1,000 races\n    0\n}"
    }
    if idx == 4 {
        return "fn eval(pc: i64, acc: i64) -> i64 {\n    if pc <= 0 { return acc }\n    become eval(pc - 1, acc + (pc & 7))  // llvm musttail call fastcc\n}\n\npub fn main() -> i64 {\n    println(eval(5_000_000, 0))  // constant 1.8 MiB stack\n    0\n}"
    }
    "use std.ui.{App, Signal, Style, Color}\n\n// One Grace codebase -> Linux GTK 4, macOS AppKit & Web WASM/DOM\npub fn main() -> i64 {\n    let app = App.new(\"Counter\")\n    let win = app.window(\"Counter\", 640, 420)\n    let count = Signal.new(0)\n    win.render(|| {\n        let n = count.get()\n        ui {\n            VStack(gap: 16, style: Style.new().fill().center().bg(Color.hex(0x050505))) {\n                Text(style: Style.new().font_size(56).bold().color(Color.hex(0xf5f3ee))) { \"$$n\" }\n                Button(style: Style.new().px(20).py(10).bg(Color.hex(0xff3b1f)).color(Color.hex(0x050505)),\n                       on_click: || { let _ = count.add(1) }) { \"+1\" }\n            }\n        }\n    })\n    app.run()\n}"
}

// ── Live Canvas Painters (HiDPI across Web Canvas2D, Cairo & CoreGraphics) ─

fn draw_arena_sim(ctx: UiCanvas, ac: i64, step: i64, cleared: bool) {
    let w = ctx.width()
    let h = ctx.height()
    ctx.clear(c_bg())

    let gap = 56.0
    let col_w = (w - gap) * 0.5
    let right_x = col_w + gap
    let cell_slot = col_w / 12.0
    let cell_sz = if cell_slot - 8.0 > 34.0 { 34.0 } else if cell_slot - 6.0 > 12.0 { cell_slot - 6.0 } else { 12.0 }

    // Left: Scoped Arena
    ctx.fill_text(0.0, 4.0, "SCOPED ARENA", 16.0, c_ink())
    ctx.fill_text(col_w - 138.0, 6.0, "135 ms · 9.8 MiB", 14.0, c_ok())
    ctx.line(0.0, 32.0, col_w, 32.0, 1.0, Color.hex(0x2a2a2a))

    var i: i64 = 0
    while i < 48 {
        let bx = ((i % 12) as f64) * cell_slot
        let by = 48.0 + ((i / 12) as f64) * (cell_sz + 10.0)
        if i < ac {
            ctx.fill_rect(bx, by, cell_sz, cell_sz, c_ink())
        } else {
            ctx.fill_rect(bx, by, cell_sz, cell_sz, Color.hex(0x151515))
        }
        i += 1
    }
    // Crisp vermilion bump-pointer cursor
    let cidx = if ac < 48 { ac } else { 47 }
    let cx = ((cidx % 12) as f64) * cell_slot
    let cy = 48.0 + ((cidx / 12) as f64) * (cell_sz + 10.0)
    ctx.fill_rect(cx, cy, 4.0, cell_sz, c_accent())
    ctx.fill_text(0.0, h - 22.0, "3-INSTR POINTER BUMP · O(1) SCOPE RESET", 12.5, c_ink3())

    // Right: Scattered Heap (deterministic fragmentation state from step + ac)
    ctx.fill_text(right_x, 4.0, "SCATTERED HEAP", 16.0, c_accent())
    ctx.fill_text(w - 144.0, 6.0, "533 ms · 17.8 MiB", 14.0, c_ink3())
    ctx.line(right_x, 32.0, w, 32.0, 1.0, Color.hex(0x2a2a2a))

    i = 0
    while i < 48 {
        let bx = right_x + ((i % 12) as f64) * cell_slot
        let by = 48.0 + ((i / 12) as f64) * (cell_sz + 10.0)
        // Deterministic hash mapping slot i to live (1), tombstoned/fragmented (2), or empty (0)
        let h1 = ((i * 2654435761 + step * 40503 + 17) / 16) % 48
        let h2 = ((i * 1597334677 + step * 110351 + 91) / 32) % 48
        var st: i64 = 0
        if !cleared && h1 < (ac * 3) / 4 {
            st = 1
        } else if h2 < (if cleared { 22 } else { 16 + (step % 8) }) {
            st = 2
        }
        if st == 1 {
            ctx.fill_rect(bx, by, cell_sz, cell_sz, c_accent())
        } else if st == 2 {
            ctx.stroke_rect(bx + 1.0, by + 1.0, cell_sz - 2.0, cell_sz - 2.0, 2.0, Color.hex(0x592018))
        } else {
            ctx.fill_rect(bx, by, cell_sz, cell_sz, Color.hex(0x151515))
        }
        i += 1
    }
    ctx.fill_text(right_x, h - 22.0, "PER-NODE MALLOC/FREE · FRAGMENTATION", 12.5, c_ink3())
}

fn draw_effect_row(ctx: UiCanvas, w: f64, y: f64, fn_name: str, req: str, ok: bool, pure: bool) {
    let col = if pure { c_ink() } else if ok { c_ok() } else { c_accent() }
    let line_col = if ok || pure { col } else { Color.hex(0x3d1612) }
    let line_x1 = 230.0
    let line_x2 = w - 270.0
    let mid_x = (line_x1 + line_x2) * 0.5

    ctx.fill_text(0.0, y + 16.0, fn_name, 19.0, c_ink())
    ctx.fill_text(line_x1, y + 4.0, req, 12.0, c_ink3())
    ctx.line(line_x1, y + 28.0, line_x2, y + 28.0, 2.0, line_col)
    ctx.fill_rect(mid_x - 6.0, y + 22.0, 12.0, 12.0, col)

    let status_x = w - 246.0
    if pure {
        ctx.fill_text(status_x, y + 18.0, "PURE · 0 CAPS", 15.0, c_ink())
    } else if ok {
        ctx.fill_text(status_x, y + 18.0, "CLEARED", 15.0, c_ok())
    } else {
        ctx.fill_text(status_x, y + 18.0, "BLOCKED · UNHANDLED_EFFECT", 14.0, c_accent())
    }
    ctx.line(0.0, y + 58.0, w, y + 58.0, 1.0, Color.hex(0x1c1c1c))
}

fn draw_effect_firewall(ctx: UiCanvas, mask: i64) {
    let w = ctx.width()
    ctx.clear(c_bg())
    let has_r = (mask & 1) != 0
    let has_w = (mask & 2) != 0
    let has_n = (mask & 4) != 0
    let has_t = (mask & 8) != 0
    let _ = has_t
    draw_effect_row(ctx, w, 4.0,   "sha256_bytes()", "with {}",                      true,           true)
    draw_effect_row(ctx, w, 70.0,  "fs_read_text()", "requires fs.Read",             has_r,          false)
    draw_effect_row(ctx, w, 136.0, "build_site()",   "requires fs.Read + fs.Write",  has_r && has_w, false)
    draw_effect_row(ctx, w, 202.0, "http_serve()",   "requires net.Listen",          has_n,          false)
}

// ── Top Navigation Bar ─────────────────────────────────────────────────────

fn build_top_bar(
    page: i64,
    doc_idx: i64,
    backend_name: str,
    go_page: fn(i64),
    go_doc: fn(i64),
    open_github: fn()
) -> UiNode {
    ui {
        HStack(style: Style.new().w_full().h(64).px(28).bg(c_bg()).border_b(1, c_line()).justify("center").items("center").shrink(0)) {
            HStack(gap: 16, style: Style.new().w_full().max_w(1320).justify("between").items("center")) {
                HStack(gap: 12, style: Style.new().items("center")) {
                    Button#brand-btn(
                        style: Style.new().px(0).py(4).bg(Color.transparent()).cursor_pointer(),
                        on_click: || { go_page(0) }
                    ) {
                        HStack(gap: 0, style: Style.new().items("center")) {
                            Text(style: Style.new().font_size(18).bold().color(c_ink())) { "GRACE" }
                            Text(style: Style.new().font_size(18).bold().color(c_accent())) { "." }
                        }
                    }
                    Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "0.2.12" }
                    HStack(gap: 6, style: Style.new().px(8).py(3).bg(c_surface()).border(1, c_line()).items("center")) {
                        Box(style: Style.new().size(6, 6).radius_full().bg(c_ok())) {}
                        Text(style: Style.new().mono().font_size(11).color(c_ink2())) { "std.ui · $backend_name" }
                    }
                }
                HStack(gap: 6, style: Style.new().items("center")) {
                    @nav_item("nav-home",    "Home",       page == 0, || { go_page(0) })
                    @nav_item("nav-docs",    "Docs",       page == 1 && doc_idx != 1, || { go_doc(0) })
                    @nav_item("nav-tour",    "Tour",       page == 1 && doc_idx == 1, || { go_doc(1) })
                    @nav_item("nav-stdlib",  "Stdlib",     page == 2, || { go_page(2) })
                    @nav_item("nav-ichor",   "vs Ichor",   page == 3, || { go_page(3) })
                    @nav_item("nav-kampfer", "vs Kampfer", page == 4, || { go_page(4) })
                    @nav_item("nav-spec",    "Spec",       page == 5, || { go_page(5) })
                    @nav_item("nav-gh",      "GitHub ↗",   false,     open_github)
                }
            }
        }
    }
}

// ── Footer Colophon ────────────────────────────────────────────────────────

fn build_footer(go_page: fn(i64), go_doc: fn(i64), go_spec: fn(i64), open_url_cb: fn(str)) -> UiNode {
    let lnk = Style.new().px(6).py(4).radius(0).mono().font_size(12).color(c_ink3()).cursor_pointer().hover(Style.new().color(c_ink()))
    ui {
        HStack(gap: 16, style: Style.new().w_full().mt(72).pt(28).pb(36).border_t(1, c_line()).justify("between").items("center").wrap()) {
            Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                "Grace 0.2.12 · Inspired by Grace Ashcroft · Built 100% in Grace std.ui"
            }
            HStack(gap: 8, style: Style.new().items("center").wrap()) {
                Button(style: lnk, on_click: || { go_doc(0) })  { "Docs" }
                Button(style: lnk, on_click: || { go_doc(1) })  { "Tour" }
                Button(style: lnk, on_click: || { go_doc(7) })  { "Native UI" }
                Button(style: lnk, on_click: || { go_page(2) }) { "Stdlib" }
                Button(style: lnk, on_click: || { go_page(4) }) { "vs Kampfer" }
                Button(style: lnk, on_click: || { go_page(3) }) { "vs Ichor" }
                Button(style: lnk, on_click: || { go_spec(0) }) { "Spec" }
                Button(style: lnk, on_click: || { go_spec(1) }) { "Grammar" }
                Button(style: lnk, on_click: || { open_url_cb("https://github.com/egoist/grace") }) { "GitHub ↗" }
                Button(style: lnk, on_click: || { open_url_cb("./std/index.html") }) { "API ↗" }
                Button(style: lnk, on_click: || { open_url_cb("./llms.txt") }) { "llms.txt" }
            }
        }
    }
}

// ── HOME VIEW ──────────────────────────────────────────────────────────────

fn build_home_view(
    backend_name: str,
    cmd_tab: Signal,
    copied_sig: Signal,
    bench_tab: Signal,
    dbm_i: Signal,
    dbm_n: Signal,
    dbm_d: Signal,
    dbm_preset: Signal,
    arena_count: Signal,
    arena_step: Signal,
    arena_auto: Signal,
    arena_cleared: Signal,
    cap_mask: Signal,
    tour_tab: Signal,
    tour_copied: Signal,
    copy_text: fn(str, Signal),
    go_page: fn(i64),
    go_doc: fn(i64),
    go_spec: fn(i64),
    open_url_cb: fn(str)
) -> UiNode {
    let ct = cmd_tab.get()
    let is_copied = copied_sig.get_bool()
    let cur_cmd = cmd_for_tab(ct)

    let bt = bench_tab.get()
    let di = dbm_i.get()
    let dn = dbm_n.get()
    let dd = dbm_d.get()
    let dp = dbm_preset.get()

    let bounds_ok = di >= 0 && di < dn
    let div_ok = dd != 0
    let all_ok = bounds_ok && div_ok
    let dbm_msg = if all_ok {
        "PROVED STATICALLY — 0 <= i < n AND d != 0 · LLVM EMITS UNCHECKED GETELEMENTPTR INBOUNDS"
    } else if !bounds_ok {
        "REJECTED BEFORE CODEGEN — DBM COUNTEREXAMPLE PLACES i OUTSIDE [0..n)"
    } else {
        "REJECTED BEFORE CODEGEN — DBM CANNOT PROVE DIVISOR d != 0"
    }

    let ac = arena_count.get()
    let astep = arena_step.get()
    let aauto = arena_auto.get_bool()
    let aclrd = arena_cleared.get_bool()

    let cm = cap_mask.get()
    let has_r = (cm & 1) != 0
    let has_w = (cm & 2) != 0
    let has_n = (cm & 4) != 0
    let has_t = (cm & 8) != 0

    let tt = tour_tab.get()
    let tc_done = tour_copied.get_bool()
    let cur_tour = tour_code(tt)

    let pure_code = "use std.str\nuse std.collections.HashMap\nuse std.crypto\n\nstruct Pair { a: i64, b: i64 }\n\npub fn main() -> i64 {\n    var m = HashMap.new()\n    m[1] = 40\n    let p = Pair { a: m[1], b: 2 }\n    let h = crypto.sha256_str(\"grace\").slice(0, 8)\n    println(str.from_i64(p.a + p.b) + \":\" + h)\n    0\n}"
    let impure_code = "use std.sys\n\npub fn main() -> i64 {\n    // Reads external argv — cannot be frozen at compile time\n    println(sys.argc())\n    0\n}"
    let ui_snippet = "use std.ui.{App, Signal, Style, Color}\n\nwin.render(|| {\n    let dark = theme.get_bool()\n    ui {\n        VStack(gap: 16, style: Style.new().p(24).bg(Color.hex(0x050505))) {\n            Text(style: Style.new().font_size(28).bold().color(Color.hex(0xf5f3ee))) {\n                \"One codebase. Zero JS VM.\"\n            }\n            WebView#docs(html: web.markdown_to_html(md), style: Style.new().flex(1))\n        }\n    }\n})"

    ui {
        ScrollView#page(style: Style.new().flex(1).w_full().bg(c_bg()).items("center")) {
            VStack(gap: 0, style: Style.new().w_full().max_w(1280).px(32).pb(40)) {

                // ── HERO: Monumental Typography ───────────────────────────
                VStack(gap: 28, style: Style.new().w_full().pt(56).pb(52)) {
                    HStack(gap: 0, style: Style.new().items("end")) {
                        Text(style: Style.new().font_size(112).bold().color(c_ink())) { "GRACE" }
                        Text(style: Style.new().font_size(112).bold().color(c_accent())) { "." }
                    }

                    VStack(gap: 10, style: Style.new().max_w(860)) {
                        Text(style: Style.new().font_size(30).bold().color(c_ink())) {
                            "A systems language that proves its own code."
                        }
                        Text(style: Style.new().font_size(20).color(c_ink3())) {
                            "Zero GC. Native LLVM, Desktop & Web UI, and Wasm32. 100% self-hosted."
                        }
                    }

                    // Interactive Command Bar
                    VStack(gap: 0, style: Style.new().w_full().max_w(860).pt(8)) {
                        HStack(gap: 0, style: Style.new().items("center")) {
                            @tab_pill("cmd-0", "install",      ct == 0, || { cmd_tab.set(0); copied_sig.set_bool(false) })
                            @tab_pill("cmd-1", "ui web",       ct == 1, || { cmd_tab.set(1); copied_sig.set_bool(false) })
                            @tab_pill("cmd-2", "supercompile", ct == 2, || { cmd_tab.set(2); copied_sig.set_bool(false) })
                            @tab_pill("cmd-3", "verify",       ct == 3, || { cmd_tab.set(3); copied_sig.set_bool(false) })
                        }
                        Button#cmd-copy-btn(
                            style: Style.new().w_full().px(20).py(16).radius(0).bg(c_surface()).border(1, c_line2()).justify("between").items("center").cursor_pointer().hover(Style.new().border_color(c_ink())),
                            on_click: || { copy_text(cur_cmd, copied_sig) }
                        ) {
                            HStack(gap: 12, style: Style.new().w_full().justify("between").items("center")) {
                                HStack(gap: 10, style: Style.new().flex(1).items("center")) {
                                    Text(style: Style.new().mono().font_size(14.5).bold().color(c_accent()).shrink(0)) { "$$" }
                                    Text(style: Style.new().mono().font_size(14.5).color(c_ink()).flex(1)) { { cur_cmd } }
                                }
                                Text(style: Style.new().mono().font_size(12).semibold().color(if is_copied { c_ok() } else { c_ink3() }).shrink(0)) {
                                    if is_copied { "COPIED" } else { "COPY" }
                                }
                            }
                        }
                    }

                    // 4-Column Architectural Metric Strip
                    Grid(cols: 4, gap: 0, style: Style.new().w_full().mt(16).border_t(1, c_line()).border_b(1, c_line())) {
                        @metric_cell("8/8",       "Speed & peak RSS wins across stdlib vs Blood 0.0.25", false)
                        @metric_cell("142 B+",    "Effect-verified --supercompile zero-libc x86-64 ELF (153 B avg)", true)
                        @metric_cell("3 Targets", "One std.ui app -> Linux GTK 4, macOS AppKit & Web WASM", true)
                        @metric_cell("<0.05ms",   "Built-in DBM solver proves bounds & div-zero statically", true)
                    }
                }

                // ── 01: PERFORMANCE — Faster. ─────────────────────────────
                @band_head(
                    "01",
                    "PERFORMANCE",
                    "Faster",
                    "8/8 speed wins and 8/8 lower peak RSS against Blood 0.0.25 across the standard library.",
                    "fastrange swisstable · ips4o+lsd radix sort · sha-ni · sse4.2 crc32c · avx2 base64 · flat-tape json"
                )
                VStack(gap: 18, style: Style.new().w_full().pt(28).pb(56)) {
                    HStack(gap: 12, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        HStack(gap: 8) {
                            @tab_pill("bench-0", "speed",  bt == 0, || { bench_tab.set(0) })
                            @tab_pill("bench-1", "memory", bt == 1, || { bench_tab.set(1) })
                            @tab_pill("bench-2", "core",   bt == 2, || { bench_tab.set(2) })
                        }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "ryzen 7 9700x · abba median · exact checksums"
                        }
                    }

                    // Table Header
                    HStack(gap: 14, style: Style.new().w_full().pb(10).border_b(1, Color.hex(0x2a2a2a)).items("center")) {
                        Text(style: Style.new().w(128).shrink(0).mono().font_size(11.5).color(c_ink3())) { "WORKLOAD" }
                        HStack(style: Style.new().flex(1).justify("between").items("center")) {
                            Text(style: Style.new().mono().font_size(11.5).color(if bt == 1 { c_ok() } else { c_accent() })) { "GRACE (LOWER = BETTER)" }
                            Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "BLOOD 0.0.25 (100%)" }
                        }
                        Text(style: Style.new().w(84).shrink(0).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "GAIN" }
                        Text(style: Style.new().w(104).shrink(0).mono().font_size(11.5).color(c_ink()).text_align("right")) { "GRACE" }
                        Text(style: Style.new().w(104).shrink(0).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "BLOOD" }
                    }

                    VStack(gap: 0, style: Style.new().w_full()) {
                        if bt == 0 {
                            @bench_row("crc32c",  333.0, "3.0×", "12.6 ms", "37.8 ms", 1)
                            @bench_row("base64",  488.0, "2.0×", "9.4 ms",  "19.3 ms", 1)
                            @bench_row("sort",    555.0, "1.8×", "11.7 ms", "21.0 ms", 1)
                            @bench_row("hashmap", 605.0, "1.7×", "13.5 ms", "22.4 ms", 1)
                            @bench_row("heap",    640.0, "1.6×", "44.1 ms", "68.9 ms", 1)
                            @bench_row("sha256",  724.0, "1.4×", "27.7 ms", "38.3 ms", 1)
                            @bench_row("json",    794.0, "1.3×", "5.6 ms",  "7.0 ms",  1)
                            @bench_row("churn*",  812.0, "1.2×", "259 ms",  "319 ms",  1)
                        } else if bt == 1 {
                            @bench_row("hashmap", 650.0, "-35%",  "20.2 MiB", "31.1 MiB", 2)
                            @bench_row("json",    948.0, "-5.2%", "20.7 MiB", "21.8 MiB", 2)
                            @bench_row("heap",    951.0, "-4.9%", "9.0 MiB",  "9.5 MiB",  2)
                            @bench_row("sort",    976.0, "-2.4%", "16.8 MiB", "17.2 MiB", 2)
                            @bench_row("churn",   979.0, "-2.1%", "9.4 MiB",  "9.6 MiB",  2)
                            @bench_row("sha256",  994.0, "-0.6%", "65.4 MiB", "65.8 MiB", 2)
                            @bench_row("crc32c",  994.0, "-0.6%", "96.8 MiB", "97.3 MiB", 2)
                            @bench_row("base64",  995.0, "-0.5%", "76.2 MiB", "76.6 MiB", 2)
                        } else {
                            @bench_row("race",    14.0,   "503×", "1.5 ms",   "760 ms",   1)
                            @bench_row("trees",   253.0,  "4.0×", "134.8 ms", "532.7 ms", 1)
                            @bench_row("vecsum",  357.0,  "2.8×", "39.8 ms",  "111.6 ms", 1)
                            @bench_row("collatz", 581.0,  "1.7×", "89.0 ms",  "153.2 ms", 1)
                            @bench_row("sieve",   905.0,  "1.1×", "117.8 ms", "130.2 ms", 1)
                            @bench_row("qsort",   1000.0, "1.0×", "148.6 ms", "147.4 ms", 0)
                            @bench_row("churn*",  1000.0, "1.0×", "259.1 ms", "257.7 ms", 0)
                        }
                    }

                    HStack(gap: 16, style: Style.new().w_full().pt(6).justify("between").items("center").wrap()) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "native --release · wait4() peak rss"
                        }
                        HStack(gap: 18) {
                            Button(style: Style.new().px(0).py(4).mono().font_size(12.5).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_page(3) }) {
                                "vs ichor (8/8 · 2.05×) →"
                            }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12.5).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_page(4) }) {
                                "vs kampfer audit (153 B · 6/6) →"
                            }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12.5).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { open_url_cb("./bench-stdlib.png") }) {
                                "full 1600×2000 poster ↗"
                            }
                        }
                    }
                }

                // ── 02: STATIC VERIFICATION — Proved. ─────────────────────
                @band_head(
                    "02",
                    "STATIC VERIFICATION",
                    "Proved",
                    "An octagon/DBM solver discharges slice bounds and division-by-zero before LLVM ever emits machine code.",
                    "when proved, llvm elides the check · when violated, compilation halts"
                )
                VStack(gap: 20, style: Style.new().w_full().pt(28).pb(56)) {
                    HStack(gap: 12, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        HStack(gap: 8) {
                            @tab_pill("dbm-p0", "safe",       dp == 0, || { dbm_preset.set(0); dbm_i.set(5);  dbm_n.set(11); dbm_d.set(4) })
                            @tab_pill("dbm-p1", "edge",       dp == 1, || { dbm_preset.set(1); dbm_i.set(10); dbm_n.set(11); dbm_d.set(4) })
                            @tab_pill("dbm-p2", "off-by-one", dp == 2, || { dbm_preset.set(2); dbm_i.set(11); dbm_n.set(11); dbm_d.set(4) })
                            @tab_pill("dbm-p3", "div zero",   dp == 3, || { dbm_preset.set(3); dbm_i.set(3);  dbm_n.set(11); dbm_d.set(0) })
                            @tab_pill("dbm-p4", "negative",   dp == 4, || { dbm_preset.set(4); dbm_i.set(-1); dbm_n.set(10); dbm_d.set(2) })
                        }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "live reactive dbm verifier · buf[i] / d"
                        }
                    }

                    // 3 Interactive Sliders
                    Grid(cols: 3, gap: 20, style: Style.new().w_full().p(18).bg(c_surface()).border(1, c_line())) {
                        VStack(gap: 6) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12.5).color(c_ink3())) { "index i" }
                                Text#dbm-i-val(style: Style.new().mono().font_size(15).bold().color(c_ink())) { "$di" }
                            }
                            Slider#dbm-sl-i(
                                style: Style.new().w_full().color(c_accent()),
                                min: -2, max: 15, value: di as f64,
                                on_slide: |v| {
                                    let iv = if v >= 0.0 { (v + 0.5) as i64 } else { (v - 0.5) as i64 }
                                    dbm_i.set(iv)
                                    dbm_preset.set(99)
                                }
                            )
                        }
                        VStack(gap: 6) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12.5).color(c_ink3())) { "buffer length n" }
                                Text#dbm-n-val(style: Style.new().mono().font_size(15).bold().color(c_ink())) { "$dn" }
                            }
                            Slider#dbm-sl-n(
                                style: Style.new().w_full().color(c_accent()),
                                min: 1, max: 14, value: dn as f64,
                                on_slide: |v| {
                                    let iv = (v + 0.5) as i64
                                    dbm_n.set(if iv < 1 { 1 } else { iv })
                                    dbm_preset.set(99)
                                }
                            )
                        }
                        VStack(gap: 6) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12.5).color(c_ink3())) { "divisor d" }
                                Text#dbm-d-val(style: Style.new().mono().font_size(15).bold().color(c_ink())) { "$dd" }
                            }
                            Slider#dbm-sl-d(
                                style: Style.new().w_full().color(c_accent()),
                                min: -2, max: 8, value: dd as f64,
                                on_slide: |v| {
                                    let iv = if v >= 0.0 { (v + 0.5) as i64 } else { (v - 0.5) as i64 }
                                    dbm_d.set(iv)
                                    dbm_preset.set(99)
                                }
                            )
                        }
                    }

                    // 14 Geometric Slice Cells
                    Grid(cols: 14, gap: 6, style: Style.new().w_full()) {
                        for k in 0..14 {
                            let in_buf = k < dn
                            let is_cur = k == di
                            if is_cur && in_buf {
                                VStack(gap: 0, style: Style.new().h(64).bg(c_ink()).border_t(5, if all_ok { c_ok() } else { c_accent() }).center()) {
                                    Text(style: Style.new().mono().font_size(20).bold().color(c_bg())) { "i" }
                                }
                            } else if is_cur && !in_buf {
                                VStack(gap: 0, style: Style.new().h(64).bg(c_accent()).center()) {
                                    Text(style: Style.new().mono().font_size(14).bold().color(c_bg())) { "OOB" }
                                }
                            } else if in_buf {
                                VStack(gap: 0, style: Style.new().h(64).bg(c_bg()).border(2, c_line2()).center()) {
                                    Text(style: Style.new().mono().font_size(15).color(c_ink2())) { "$k" }
                                }
                            } else {
                                VStack(gap: 0, style: Style.new().h(64).bg(c_bg()).border(1, Color.hex(0x1c1c1c)).center()) {
                                    Text(style: Style.new().mono().font_size(15).color(Color.hex(0x484744))) { "$k" }
                                }
                            }
                        }
                    }

                    // 3 Oversized Mathematical Proof Constraints
                    Grid(cols: 3, gap: 20, style: Style.new().w_full().pt(16).border_t(1, c_line())) {
                        VStack(gap: 6) {
                            Text(style: Style.new().mono().font_size(26).bold().color(c_ink())) { "0 - i <= 0" }
                            Text(style: Style.new().mono().font_size(12.5).semibold().color(if di >= 0 { c_ok() } else { c_accent() })) {
                                if di >= 0 { "PROVED · LOWER BOUND" } else { "VIOLATED · NEGATIVE INDEX" }
                            }
                        }
                        VStack(gap: 6) {
                            Text(style: Style.new().mono().font_size(26).bold().color(c_ink())) { "i - n <= -1" }
                            Text(style: Style.new().mono().font_size(12.5).semibold().color(if di < dn { c_ok() } else { c_accent() })) {
                                if di < dn { "PROVED · CHECK ELIDED" } else { "VIOLATED · OUT OF BOUNDS" }
                            }
                        }
                        VStack(gap: 6) {
                            Text(style: Style.new().mono().font_size(26).bold().color(c_ink())) { "d != 0" }
                            Text(style: Style.new().mono().font_size(12.5).semibold().color(if div_ok { c_ok() } else { c_accent() })) {
                                if div_ok { "PROVED · SDIV SAFE" } else { "VIOLATED · DIVIDE BY ZERO" }
                            }
                        }
                    }

                    Box(style: Style.new().w_full().px(16).py(12).bg(if all_ok { c_ok().alpha(0.08) } else { c_accent().alpha(0.10) }).border_l(3, if all_ok { c_ok() } else { c_accent() })) {
                        Text#dbm-caption(style: Style.new().mono().font_size(12.5).semibold().color(if all_ok { c_ok() } else { c_accent() })) {
                            { dbm_msg }
                        }
                    }
                }

                // ── 03: MEMORY MODEL — Zero trace. ────────────────────────
                @band_head(
                    "03",
                    "MEMORY MODEL",
                    "Zero trace",
                    "Scoped arenas bump a pointer in three instructions and vanish in O(1) at scope exit.",
                    "lifetime-free provenance blocks escapes · non-lexical drops reclaim dead buffers at last use"
                )
                VStack(gap: 18, style: Style.new().w_full().pt(28).pb(56)) {
                    HStack(gap: 12, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        HStack(gap: 8) {
                            @action_btn("arena-alloc", "+ allocate", true, || {
                                let cur = arena_count.peek()
                                if cur + 4 > 48 {
                                    arena_count.set(0)
                                    arena_cleared.set_bool(true)
                                } else {
                                    arena_count.set(cur + 4)
                                    arena_cleared.set_bool(false)
                                }
                                let _ = arena_step.add(1)
                            })
                            @action_btn("arena-reset", "exit scope", false, || {
                                arena_count.set(0)
                                arena_cleared.set_bool(true)
                                let _ = arena_step.add(1)
                            })
                            @action_btn("arena-auto", if aauto { "pause" } else { "resume" }, false, || {
                                let _ = arena_auto.toggle()
                            })
                        }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "10.6M binary tree nodes · 4.0× faster than per-node heap"
                        }
                    }

                    Canvas#arena-canvas(
                        style: Style.new().w_full().h(268).bg(c_bg()),
                        on_draw: |ctx| { draw_arena_sim(ctx, ac, astep, aclrd) }
                    )
                }

                // ── 04: ALGEBRAIC EFFECTS — Contained. ────────────────────
                @band_head(
                    "04",
                    "ALGEBRAIC EFFECTS",
                    "Contained",
                    "Every filesystem, clock, and socket call lives in the function's with row. Zero ambient authority.",
                    "swap real clocks for task.deterministic(42) to replay concurrency races natively"
                )
                VStack(gap: 18, style: Style.new().w_full().pt(28).pb(56)) {
                    HStack(gap: 12, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        HStack(gap: 8) {
                            @cap_pill("cap-0", "fs.Read",    has_r, || { cap_mask.set(cap_mask.peek() ^ 1) })
                            @cap_pill("cap-1", "fs.Write",   has_w, || { cap_mask.set(cap_mask.peek() ^ 2) })
                            @cap_pill("cap-2", "net.Listen", has_n, || { cap_mask.set(cap_mask.peek() ^ 4) })
                            @cap_pill("cap-3", "time.Clock", has_t, || { cap_mask.set(cap_mask.peek() ^ 8) })
                        }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "toggle capabilities to inspect static firewall"
                        }
                    }

                    Canvas#effect-canvas(
                        style: Style.new().w_full().h(268).bg(c_bg()),
                        on_draw: |ctx| { draw_effect_firewall(ctx, cm) }
                    )
                }

                // ── 05: SUPERCOMPILATION — 142 B. ─────────────────────────
                @band_head(
                    "05",
                    "SUPERCOMPILATION",
                    "142 B",
                    "When Grace's effect system proves a program is pure and closed, --supercompile emits a 142 B + payload zero-libc x86-64 ELF directly from pure Grace.",
                    "64 b elf64_ehdr + 56 b elf64_phdr + 22 b syscall stub · impure programs fall back to native llvm -o3"
                )
                VStack(gap: 20, style: Style.new().w_full().pt(28).pb(56)) {
                    // 4-Segment Proportional ELF-64 Map
                    HStack(gap: 0, style: Style.new().w_full().border(1, c_line2())) {
                        VStack(gap: 4, style: Style.new().flex(4).p(14).bg(c_surface()).border_r(1, c_line2())) {
                            Text(style: Style.new().mono().font_size(16).bold().color(c_ink())) { "64 B" }
                            Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "Elf64_Ehdr (0x00..0x3F)" }
                        }
                        VStack(gap: 4, style: Style.new().flex(3.5).p(14).bg(c_surface()).border_r(1, c_line2())) {
                            Text(style: Style.new().mono().font_size(16).bold().color(c_ink())) { "56 B" }
                            Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "Elf64_Phdr PT_LOAD RX" }
                        }
                        VStack(gap: 4, style: Style.new().flex(2.2).p(14).bg(c_accent().alpha(0.14)).border_r(1, c_line2())) {
                            Text(style: Style.new().mono().font_size(16).bold().color(c_accent())) { "22 B" }
                            Text(style: Style.new().mono().font_size(11.5).color(c_ink2())) { "_start: write + exit" }
                        }
                        VStack(gap: 4, style: Style.new().flex(2.0).p(14).bg(c_ok().alpha(0.10))) {
                            Text(style: Style.new().mono().font_size(16).bold().color(c_ok())) { "payload" }
                            Text(style: Style.new().mono().font_size(11.5).color(c_ink2())) { "stdout bytes" }
                        }
                    }

                    // Pure vs Impure Code Comparison
                    Grid(cols: 2, gap: 20, style: Style.new().w_full()) {
                        VStack(gap: 0, style: Style.new().bg(c_surface()).border(1, c_line())) {
                            HStack(style: Style.new().w_full().px(16).py(12).border_b(1, c_line()).justify("between").items("center").shrink(0)) {
                                Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "pure closed · structs + map + sha-256" }
                                Text(style: Style.new().mono().font_size(12).bold().color(c_ok()).shrink(0)) { "-> 155 B ELF" }
                            }
                            VStack(gap: 0, style: Style.new().w_full().grow(1).p(16)) {
                                Text(style: Style.new().w_full().mono().font_size(12.5).color(c_ink2())) { { pure_code } }
                            }
                            VStack(gap: 4, style: Style.new().w_full().px(16).py(12).bg(c_bg()).border_t(1, c_line()).shrink(0)) {
                                Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "$$ grace build pure.grace --supercompile -o pure" }
                                Text(style: Style.new().mono().font_size(11.5).color(c_ok())) { "supercompiled pure (155 B zero-libc x86-64 ELF, pure-effect verified) · 0.05 ms" }
                            }
                        }

                        VStack(gap: 0, style: Style.new().bg(c_surface()).border(1, c_line())) {
                            HStack(style: Style.new().w_full().px(16).py(12).border_b(1, c_line()).justify("between").items("center").shrink(0)) {
                                Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "impure · cli args, fs, net, or time" }
                                Text(style: Style.new().mono().font_size(12).bold().color(c_accent()).shrink(0)) { "-> native llvm -O3" }
                            }
                            VStack(gap: 0, style: Style.new().w_full().grow(1).p(16)) {
                                Text(style: Style.new().w_full().mono().font_size(12.5).color(c_ink2())) { { impure_code } }
                            }
                            VStack(gap: 4, style: Style.new().w_full().px(16).py(12).bg(c_bg()).border_t(1, c_line()).shrink(0)) {
                                Text(style: Style.new().mono().font_size(11.5).color(c_ink3())) { "$$ grace build cli.grace --supercompile -o cli" }
                                Text(style: Style.new().mono().font_size(11.5).color(c_accent())) { "note: --supercompile skipped (calls impure stdlib `std.sys.argc`); building native LLVM binary" }
                            }
                        }
                    }

                    HStack(gap: 16, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                            "153 B avg ELF vs Kampfer 167 B · 6/6 mutation soundness vs 0/6 · 0 hardcoded cheats"
                        }
                        HStack(gap: 18) {
                            Button(style: Style.new().px(0).py(4).mono().font_size(12.5).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_page(4) }) {
                                "full vs kampfer audit →"
                            }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12.5).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(14) }) {
                                "supercompiler docs →"
                            }
                        }
                    }
                }

                // ── 06: NATIVE & WEB UI — Everywhere. ─────────────────────
                @band_head(
                    "06",
                    "NATIVE & WEB UI",
                    "Everywhere",
                    "Write one declarative std.ui codebase with order-independent Style values, Signals, HiDPI Canvas, and embedded WebView — ship native on Linux, macOS, and the Web.",
                    "this entire website is site/app.grace compiled to wasm + real dom · zero js vm · zero gc · zero electron"
                )
                VStack(gap: 20, style: Style.new().w_full().pt(28).pb(56)) {
                    Grid(cols: 3, gap: 16, style: Style.new().w_full()) {
                        VStack(gap: 8, style: Style.new().p(20).bg(c_surface()).border(1, c_line())) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12).color(c_accent())) { "LINUX DESKTOP" }
                                Text(style: Style.new().mono().font_size(11.5).color(c_ok())) { "~180 KB" }
                            }
                            Text(style: Style.new().font_size(18).bold().color(c_ink())) { "GDK 4 / GTK 4 + GSK" }
                            Text(style: Style.new().font_size(13.5).color(c_ink3())) {
                                "Pure C dlopen with GPU-accelerated GSK scene graph, Pango/Cairo text & canvas, and lazy WebKitGTK 6.0 with zero-airspace native overlays."
                            }
                        }
                        VStack(gap: 8, style: Style.new().p(20).bg(c_surface()).border(1, c_line())) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12).color(c_accent())) { "MACOS DESKTOP" }
                                Text(style: Style.new().mono().font_size(11.5).color(c_ok())) { "~174 KB" }
                            }
                            Text(style: Style.new().font_size(18).bold().color(c_ink())) { "AppKit + WKWebView" }
                            Text(style: Style.new().font_size(13.5).color(c_ink3())) {
                                "Direct ObjC runtime bridge linking ONLY libSystem.B.dylib. CoreGraphics Retina 2× rendering, QuartzCore CALayer, and native WKWebView IPC."
                            }
                        }
                        VStack(gap: 8, style: Style.new().p(20).bg(c_surface()).border(1, c_ok())) {
                            HStack(style: Style.new().w_full().justify("between").items("center")) {
                                Text(style: Style.new().mono().font_size(12).color(c_ok())) { "WEB (--target web)" }
                                Text(style: Style.new().mono().font_size(11.5).color(c_ok())) { "LIVE NOW: $backend_name" }
                            }
                            Text(style: Style.new().font_size(18).bold().color(c_ink())) { "Wasm32 + Zero-Dep DOM" }
                            Text(style: Style.new().font_size(13.5).color(c_ink3())) {
                                "Compiles to a compact WASI reactor streaming binary DOM patches, HiDPI Canvas2D, and sandboxed iframe WebViews — or one single .html file."
                            }
                        }
                    }

                    VStack(gap: 0, style: Style.new().w_full().bg(c_surface()).border(1, c_line())) {
                        HStack(style: Style.new().w_full().px(16).py(11).border_b(1, c_line()).justify("between").items("center")) {
                            Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                                "grace run site/app.grace  ·  grace run site/app.grace --target web"
                            }
                            Button(style: Style.new().px(0).py(2).mono().font_size(12).color(c_accent()).cursor_pointer().hover(Style.new().color(c_ink())), on_click: || { go_doc(7) }) {
                                "read std.ui guide →"
                            }
                        }
                        Text(style: Style.new().w_full().p(18).mono().font_size(13).color(c_ink2())) { { ui_snippet } }
                    }
                }

                // ── 07: SELF-HOSTED — Built in Grace. ─────────────────────
                @band_head(
                    "07",
                    "SELF-HOSTED",
                    "Built in Grace",
                    "A 100% self-hosted compiler with 31 stdlib modules, unified html & ui view DSL, and a direct pure-Grace LLVM & Wasm32 pipeline.",
                    "stage-1 == stage-2 bit-identical llvm ir & elf · zero rust · zero node · zero wasm-ld"
                )
                VStack(gap: 16, style: Style.new().w_full().pt(28).pb(56)) {
                    HStack(gap: 12, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        HStack(gap: 8, style: Style.new().wrap()) {
                            @tab_pill("tour-0", "arenas & borrows",     tt == 0, || { tour_tab.set(0); tour_copied.set_bool(false) })
                            @tab_pill("tour-1", "comptime & tagged",    tt == 1, || { tour_tab.set(1); tour_copied.set_bool(false) })
                            @tab_pill("tour-2", "requires & toml/yaml", tt == 2, || { tour_tab.set(2); tour_copied.set_bool(false) })
                            @tab_pill("tour-3", "deterministic race",   tt == 3, || { tour_tab.set(3); tour_copied.set_bool(false) })
                            @tab_pill("tour-4", "musttail",             tt == 4, || { tour_tab.set(4); tour_copied.set_bool(false) })
                            @tab_pill("tour-5", "native & web ui",      tt == 5, || { tour_tab.set(5); tour_copied.set_bool(false) })
                        }
                        Button#tour-copy(
                            style: Style.new().px(14).py(7).radius(0).mono().font_size(12).bg(c_surface()).color(if tc_done { c_ok() } else { c_ink3() }).border(1, c_line2()).shrink(0).cursor_pointer().hover(Style.new().color(c_ink())),
                            on_click: || { copy_text(cur_tour, tour_copied) }
                        ) { if tc_done { "copied" } else { "copy" } }
                    }

                    Box(style: Style.new().w_full().p(22).bg(c_surface()).border(1, c_line())) {
                        Text#tour-code-out(style: Style.new().w_full().mono().font_size(13.5).color(c_ink2())) {
                            { cur_tour }
                        }
                    }

                    HStack(gap: 16, style: Style.new().w_full().justify("between").items("center").wrap()) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "deep-dive core feature docs:" }
                        HStack(gap: 16, style: Style.new().wrap()) {
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(2) }) { "comptime →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(3) }) { "borrows & arenas →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(4) }) { "dbm & requires →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(5) }) { "effects →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(6) }) { "become / ffi / wasm →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(7) }) { "native & web ui →" }
                            Button(style: Style.new().px(0).py(4).mono().font_size(12).color(c_ink2()).cursor_pointer().hover(Style.new().color(c_accent())), on_click: || { go_doc(9) }) { "toml / yaml / simd →" }
                        }
                    }
                }

                // ── CLOSING MONUMENT CTA LIST ─────────────────────────────
                VStack(gap: 24, style: Style.new().w_full().pt(64).border_t(1, c_line())) {
                    HStack(gap: 0, style: Style.new().items("end")) {
                        Text(style: Style.new().font_size(52).bold().color(c_ink())) { "Start writing Grace" }
                        Text(style: Style.new().font_size(52).bold().color(c_accent())) { "." }
                    }
                    VStack(gap: 0, style: Style.new().w_full().border_t(1, c_line())) {
                        @cta_row("cta-docs",     "Documentation & Tour",     "Overview, Language Tour, Core Features (Comptime, Borrows, DBM, Effects, Tail Calls) & Guides", "→", || { go_doc(0) })
                        @cta_row("cta-ui",       "Native & Web UI (std.ui)", "One Grace codebase compiling to Linux GTK 4, macOS AppKit, and zero-dep Web WASM/DOM",         "→", || { go_doc(7) })
                        @cta_row("cta-comptime", "Comptime & Core Features", "comptime, include_str, re\"...\"/sql\"...\", split borrows, requires/DBM, effects & FFI",      "→", || { go_doc(2) })
                        @cta_row("cta-stdlib",   "Standard Library (31)",    "Searchable 31-module catalog (std.ui, std.ann, std.gguf, std.simd, std.toml, std.yaml, crypto)", "→", || { go_page(2) })
                        @cta_row("cta-ichor",    "Grace 0.2.10 vs Ichor",    "8/8 sweep on default -O3 (2.05× geomean) · full ARM64 + x86_64 SIMD/crypto parity",            "→", || { go_page(3) })
                        @cta_row("cta-kampfer",  "Grace 0.2.8 vs Kampfer",   "153 B effect-verified ELF (vs 167 B) · 6/6 soundness proofs vs 0/6 · real -O3 speedups",       "→", || { go_page(4) })
                        @cta_row("cta-spec",     "Architecture & Design",    "Provenance, algebraic effects, DBM prover, comptime, Blood vs Rust vs Grace (DESIGN.md)",      "→", || { go_spec(0) })
                        @cta_row("cta-grammar",  "Formal Spec & Grammar",    "Complete EBNF grammar, lexical rules, type/effect semantics & worked examples (GRACE.md)",     "→", || { go_spec(1) })
                        @cta_row("cta-gh",       "GitHub Repository",        "100% self-hosted Grace compiler, runtime, tests, benchmarks & this website (site/app.grace)",  "↗", || { open_url_cb("https://github.com/egoist/grace") })
                    }
                }

                @build_footer(go_page, go_doc, go_spec, open_url_cb)
            }
        }
    }
}

// ── DOCS VIEW (2-Pane Pinned Sidebar + Embedded Markdown WebView) ──────────

fn sidebar_doc_btn(id: str, label: str, active: bool, on_press: fn()) -> UiNode {
    let base = Style.new().w_full().px(14).py(8).radius(0).font_size(13.5).justify("start").cursor_pointer()
    let st = if active {
        base.bg(c_surface()).color(c_ink()).semibold().border_l(2, c_accent())
    } else {
        base.color(c_ink3()).border_l(2, Color.transparent()).hover(Style.new().color(c_ink()).bg(Color.hex(0x0a0a0a)))
    }
    ui {
        Button(id: id, style: st, on_click: on_press) { { label } }
    }
}

fn build_docs_view(
    doc_idx: Signal,
    has_wv: bool,
    go_page: fn(i64),
    go_doc: fn(i64),
    go_spec: fn(i64),
    on_wv_msg: fn(str),
    open_url_cb: fn(str)
) -> UiNode {
    let cur = doc_idx.get()
    let kicker = doc_kicker(cur)
    let title = doc_label(cur)
    let has_prev = cur > 0
    let has_next = cur + 1 < DOC_COUNT
    let raw_md = doc_md(cur)
    let html_doc = wrap_editorial_html(kicker, raw_md)

    ui {
        HStack(gap: 0, style: Style.new().flex(1).w_full().bg(c_bg())) {
            // Pinned Left Sidebar
            ScrollView#docs-sidebar(gap: 20, style: Style.new().w(276).h_full().shrink(0).px(14).py(22).bg(c_bg()).border_r(1, c_line())) {
                VStack(gap: 4, style: Style.new().w_full()) {
                    Text(style: Style.new().px(14).pb(4).mono().font_size(11).color(c_ink3())) { "GETTING STARTED" }
                    for i in 0..2 {
                        let sl = doc_slug(i)
                        @sidebar_doc_btn("doc-$sl", doc_label(i), cur == i, || { go_doc(i) })
                    }
                }
                VStack(gap: 4, style: Style.new().w_full()) {
                    Text(style: Style.new().px(14).pb(4).mono().font_size(11).color(c_ink3())) { "CORE FEATURES" }
                    for i in 2..7 {
                        let sl = doc_slug(i)
                        @sidebar_doc_btn("doc-$sl", doc_label(i), cur == i, || { go_doc(i) })
                    }
                }
                VStack(gap: 4, style: Style.new().w_full()) {
                    Text(style: Style.new().px(14).pb(4).mono().font_size(11).color(c_ink3())) { "GUIDES" }
                    for i in 7..15 {
                        let sl = doc_slug(i)
                        @sidebar_doc_btn("doc-$sl", doc_label(i), cur == i, || { go_doc(i) })
                    }
                }
                VStack(gap: 4, style: Style.new().w_full().pt(8).border_t(1, c_line())) {
                    Text(style: Style.new().px(14).pb(4).mono().font_size(11).color(c_ink3())) { "REFERENCE" }
                    @sidebar_doc_btn("doc-ref-std",   "Stdlib Catalog (31) →",    false, || { go_page(2) })
                    @sidebar_doc_btn("doc-ref-spec",  "Architecture (DESIGN.md)", false, || { go_spec(0) })
                    @sidebar_doc_btn("doc-ref-grm",   "Formal Grammar (GRACE.md)", false, || { go_spec(1) })
                    @sidebar_doc_btn("doc-ref-api",   "Full API Reference ↗",     false, || { open_url_cb("./std/index.html") })
                }
            }

            // Right Content Pane
            VStack(gap: 0, style: Style.new().flex(1).h_full().bg(c_bg())) {
                HStack(gap: 12, style: Style.new().w_full().h(52).px(24).bg(c_surface()).border_b(1, c_line()).justify("between").items("center").shrink(0)) {
                    HStack(gap: 10, style: Style.new().flex(1).items("center")) {
                        Text(style: Style.new().mono().font_size(11.5).color(c_accent()).shrink(0).truncate()) { { kicker } }
                        Text(style: Style.new().mono().font_size(11.5).color(c_line2()).shrink(0)) { "·" }
                        Text#doc-cur-title(style: Style.new().font_size(14).semibold().color(c_ink()).truncate()) { { title } }
                    }
                    HStack(gap: 8, style: Style.new().items("center").shrink(0)) {
                        if has_prev {
                            Button#doc-prev(
                                style: Style.new().px(12).py(6).radius(0).mono().font_size(12).bg(c_bg()).color(c_ink2()).border(1, c_line2()).shrink(0).cursor_pointer().hover(Style.new().color(c_ink()).border_color(c_ink())),
                                on_click: || { go_doc(cur - 1) }
                            ) { "← Prev" }
                        }
                        if has_next {
                            Button#doc-next(
                                style: Style.new().px(12).py(6).radius(0).mono().font_size(12).bg(c_bg()).color(c_ink2()).border(1, c_line2()).shrink(0).cursor_pointer().hover(Style.new().color(c_ink()).border_color(c_accent())),
                                on_click: || { go_doc(cur + 1) }
                            ) { "Next →" }
                        }
                    }
                }
                if has_wv {
                    WebView#doc-webview(
                        html: html_doc,
                        style: Style.new().flex(1).w_full().bg(c_bg()),
                        on_message: on_wv_msg
                    )
                } else {
                    @native_markdown_reader(kicker, raw_md)
                }
            }
        }
    }
}

// ── STDLIB CATALOG VIEW (Searchable 31-Module Directory) ───────────────────

const STDLIB_COUNT: i64 = 31

fn std_mod_name(i: i64) -> str {
    if i == 0  { return "std.ui" }
    if i == 1  { return "std.ann" }
    if i == 2  { return "std.gguf" }
    if i == 3  { return "std.web" }
    if i == 4  { return "std.simd" }
    if i == 5  { return "std.toml" }
    if i == 6  { return "std.yaml" }
    if i == 7  { return "std.json" }
    if i == 8  { return "std.crypto" }
    if i == 9  { return "std.collections" }
    if i == 10 { return "std.sort" }
    if i == 11 { return "std.http" }
    if i == 12 { return "std.regex" }
    if i == 13 { return "std.fs" }
    if i == 14 { return "std.cli" }
    if i == 15 { return "std.effects" }
    if i == 16 { return "std.mem" }
    if i == 17 { return "std.hint" }
    if i == 18 { return "std.str" }
    if i == 19 { return "std.bytes" }
    if i == 20 { return "std.bits" }
    if i == 21 { return "std.hash" }
    if i == 22 { return "std.enc" }
    if i == 23 { return "std.math" }
    if i == 24 { return "std.rand" }
    if i == 25 { return "std.sync" }
    if i == 26 { return "std.sys" }
    if i == 27 { return "std.io" }
    if i == 28 { return "std.time" }
    if i == 29 { return "std.test" }
    "std.prelude"
}

fn std_mod_cat(i: i64) -> str {
    if i == 0 || i == 3 || i == 11 { return "UI & Web" }
    if i == 1 || i == 2 || i == 4 || i == 5 || i == 6 || i == 7 || i == 8 || i == 10 || i == 12 || i == 21 || i == 22 { return "Data & SIMD" }
    if i == 13 || i == 14 || i == 26 || i == 27 || i == 28 || i == 29 { return "OS & Tooling" }
    "Core & Systems"
}

fn std_mod_desc(i: i64) -> str {
    if i == 0  { return "Cross-platform native & web UI (GDK 4/GTK 4, macOS AppKit, Web WASM/DOM) with Style, Color, Signals, Canvas & WebView." }
    if i == 1  { return "Pure-Grace SIMD vector search (HNSW, IVF-Flat, Product Quantization, cosine/L2/dot kernels) with zero native ML deps." }
    if i == 2  { return "Pure-Grace GGUF v2/v3 parser and quantized transformer inference (Q4_0/Q4_K/Q8_0/F16/F32, RoPE, GQA, KV cache)." }
    if i == 3  { return "Compile-time html {} & ui {} node runtime, Markdown->HTML engine, CSS minifier, and Wasm32 island helpers." }
    if i == 4  { return "Portable hardware-dispatched 128/256-bit SIMD vectors (AVX2 & ARM64 NEON) with zero-overhead lowering." }
    if i == 5  { return "Zero-copy SIMD TOML v1.0 parser running at 1.55 GB/s with typed dot-path accessors." }
    if i == 6  { return "Zero-copy SIMD YAML 1.2 parser running at 1.21 GB/s supporting nested maps, sequences, and multiline scalars." }
    if i == 7  { return "Flat-tape SSE2/NEON JSON parser & serializer with zero per-node heap allocations." }
    if i == 8  { return "Hardware-accelerated SHA-256 (SHA-NI & ARMv8 Crypto), HMAC-SHA256, CSPRNG, and constant-time comparison." }
    if i == 9  { return "SIMD SwissTable HashMap, 4-ary prefetched Floyd BinaryHeap, unboxed Vec[T], StrVec & StringBuilder." }
    if i == 10 { return "L1-resident 128-way IPS4o + 12-bit LSD radix sort with deterministic O(N log N) fallback." }
    if i == 11 { return "Native HTTP/1.1 multi-route server, static directory server, and HTTP client with typed algebraic net effects." }
    if i == 12 { return "Linear-time NFA/Thompson regular expression engine with compile-time checked re\"...\" literals." }
    if i == 13 { return "Capability-typed filesystem I/O (fs.Read / fs.Write), recursive directory walk, globbing, and path manipulation." }
    if i == 14 { return "Ergonomic CLI argument parser, subcommand dispatch, terminal width detection, and ANSI color helpers." }
    if i == 15 { return "Built-in capability effect definitions (fs, net, time, Console) and deterministic concurrency scheduler." }
    if i == 16 { return "Scoped O(1) bump Arena allocator, raw buffer utilities, alignment helpers, and explicit drop control." }
    if i == 17 { return "Compiler optimization hints: likely/unlikely branch prediction, prefetch, black_box, and unreachable." }
    if i == 18 { return "UTF-8 string operations: slice, find, split, replace_all, lines, trim, case conversion & integer/float formatting." }
    if i == 19 { return "Growable byte buffer with zero-copy slicing, little/big-endian integer encoding, and hex formatting." }
    if i == 20 { return "Zero-cost bit manipulation intrinsics: popcount, clz, ctz, rotate left/right, and byte swaps." }
    if i == 21 { return "4-way hardware CRC-32C (SSE4.2 & ARMv8 CRC32), wyhash, FNV-1a, and fast avalanche mixing." }
    if i == 22 { return "AVX2 Muła-Lemire & ARM64 NEON Base64/Base64URL codecs, hex encoding, and URL percent encoding." }
    if i == 23 { return "IEEE-754 floating-point math, transcendental functions, clamping, rounding, and integer arithmetic helpers." }
    if i == 24 { return "Fast deterministic xoshiro256** & splitmix64 PRNGs plus OS entropy seeding." }
    if i == 25 { return "Atomic primitives, mutexes, channels, and scoped task synchronization." }
    if i == 26 { return "Process arguments, environment variables, subprocess execution with stdout/stderr capture, and exit codes." }
    if i == 27 { return "Buffered standard input/output/error streams and formatted printing." }
    if i == 28 { return "Monotonic nanosecond clock, wall clock, duration literals (10.ms), and sleep." }
    if i == 29 { return "Built-in assertion helpers, property checks, and structured test runner integration." }
    "Auto-imported core types, Option/Result helpers, panic/assert, and ubiquitous utilities."
}

fn std_mod_exports(i: i64) -> str {
    if i == 0  { return "App · Window · Style · Color · Signal · StrSignal · UiCanvas" }
    if i == 1  { return "HnswIndex · IvfFlatIndex · FlatIndex · dot_f32 · l2_sq_f32" }
    if i == 2  { return "GgufFile · LlamaModel · KvCache · forward · generate" }
    if i == 3  { return "UiNode · markdown_to_html · minify_css · slugify" }
    if i == 4  { return "f32x8 · i64x4 · u8x16 · load · store · hsum" }
    if i == 5  { return "TomlDoc.parse · get_path · get_path_i64 · get_path_bool" }
    if i == 6  { return "YamlDoc.parse · get_path · get_path_i64" }
    if i == 7  { return "JsonDoc.parse · get_str · get_i64 · stringify" }
    if i == 8  { return "sha256_str · sha256_bytes · hmac_sha256" }
    if i == 9  { return "HashMap · BinaryHeap · Vec · StrVec · StringBuilder" }
    if i == 10 { return "sort_i64 · sort_f64 · is_sorted" }
    if i == 11 { return "Server · serve_dir · get · post · Response" }
    if i == 12 { return "Regex.compile · is_match · find · replace_all" }
    if i == 13 { return "read_text · write_text · list_dir · walk · glob" }
    if i == 14 { return "ArgParser · flag · option · ansi_bold" }
    if i == 15 { return "fs.Read · fs.Write · net.Listen · time.Clock" }
    if i == 16 { return "Arena.new · Bytes.zeroed · size_of · align_of" }
    if i == 17 { return "likely · unlikely · prefetch · black_box" }
    if i == 18 { return "concat · slice · split · contains · replace_all" }
    if i == 19 { return "Bytes · push · read_u32_le · to_hex" }
    if i == 20 { return "popcnt · clz · ctz · rotl · bswap64" }
    if i == 21 { return "crc32c · wyhash · fnv1a" }
    if i == 22 { return "base64_encode · base64_decode · hex_encode" }
    if i == 23 { return "sin · cos · sqrt · floor · clamp" }
    if i == 24 { return "Rng.seed · next_u64 · range_i64" }
    if i == 25 { return "AtomicI64 · Mutex · Channel" }
    if i == 26 { return "argc · arg · env · exec_argv · exec_capture" }
    if i == 27 { return "print · println · eprintln · read_line" }
    if i == 28 { return "now_ns · unix_s · sleep_ms" }
    if i == 29 { return "assert_eq · assert_ne · approx_eq" }
    "println · assert · panic · Option · Result"
}

fn std_matches(i: i64, q: str, cat_idx: i64) -> bool {
    let cat = std_mod_cat(i)
    if cat_idx == 1 && !str.eq(cat, "Core & Systems") { return false }
    if cat_idx == 2 && !str.eq(cat, "Data & SIMD") { return false }
    if cat_idx == 3 && !str.eq(cat, "UI & Web") { return false }
    if cat_idx == 4 && !str.eq(cat, "OS & Tooling") { return false }
    if q.len() == 0 { return true }
    let lq = str.to_lower(q)
    if str.contains(str.to_lower(std_mod_name(i)), lq) { return true }
    if str.contains(str.to_lower(std_mod_desc(i)), lq) { return true }
    str.contains(str.to_lower(std_mod_exports(i)), lq)
}

fn build_stdlib_view(
    search_sig: StrSignal,
    cat_sig: Signal,
    go_page: fn(i64),
    go_doc: fn(i64),
    go_spec: fn(i64),
    open_url_cb: fn(str)
) -> UiNode {
    let q = search_sig.get()
    let ci = cat_sig.get()
    var match_count: i64 = 0
    var mi: i64 = 0
    while mi < STDLIB_COUNT {
        if std_matches(mi, q, ci) { match_count += 1 }
        mi += 1
    }

    ui {
        ScrollView#page(style: Style.new().flex(1).w_full().bg(c_bg()).items("center")) {
            VStack(gap: 28, style: Style.new().w_full().max_w(1280).px(32).pt(48).pb(40)) {
                VStack(gap: 14, style: Style.new().w_full()) {
                    HStack(gap: 8) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "STANDARD LIBRARY" }
                        Text(style: Style.new().mono().font_size(12).color(c_accent())) { "/" }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "31 ZERO-DEPENDENCY MODULES" }
                    }
                    HStack(gap: 0, style: Style.new().items("end")) {
                        Text(style: Style.new().font_size(60).bold().color(c_ink())) { "Batteries included" }
                        Text(style: Style.new().font_size(60).bold().color(c_accent())) { "." }
                    }
                    Text(style: Style.new().font_size(18).color(c_ink3()).max_w(820)) {
                        "SIMD-accelerated crypto, SwissTable, IPS4o sort, 1.55 GB/s TOML, 1.21 GB/s YAML, flat-tape JSON, HTTP/1.1, Regex, and cross-platform Native & Web UI — all embedded directly in the Grace compiler."
                    }
                    HStack(gap: 12, style: Style.new().pt(6).wrap()) {
                        @action_btn("std-api-btn", "Open Searchable API Reference (grace doc) ↗", true, || { open_url_cb("./std/index.html") })
                        @action_btn("std-md-btn",  "Read STDLIB.md Benchmarks", false, || { go_spec(2) })
                        @action_btn("std-data-btn", "JSON, TOML, YAML & SIMD Guide →", false, || { go_doc(9) })
                    }
                }

                // Live Search & Category Filter Bar
                HStack(gap: 14, style: Style.new().w_full().pt(16).border_t(1, c_line()).justify("between").items("center").wrap()) {
                    Input#stdlib-search(
                        value: q,
                        placeholder: "Filter modules (ui, simd, toml, crypto...)",
                        style: Style.new().w(380).h(40).px(14).radius(0).mono().font_size(13).bg(c_surface()).color(c_ink()).border(1, c_line2()).focus(Style.new().border_color(c_accent())),
                        on_change: |v| { search_sig.set(v) }
                    )
                    HStack(gap: 8, style: Style.new().wrap()) {
                        @tab_pill("cat-0", "All (31)",       ci == 0, || { cat_sig.set(0) })
                        @tab_pill("cat-1", "Core & Systems", ci == 1, || { cat_sig.set(1) })
                        @tab_pill("cat-2", "Data & SIMD",    ci == 2, || { cat_sig.set(2) })
                        @tab_pill("cat-3", "UI & Web",       ci == 3, || { cat_sig.set(3) })
                        @tab_pill("cat-4", "OS & Tooling",   ci == 4, || { cat_sig.set(4) })
                    }
                }

                Text#stdlib-count(style: Style.new().mono().font_size(12).color(c_ink3())) {
                    "Showing $match_count of $STDLIB_COUNT modules"
                }

                Grid(cols: 3, gap: 14, style: Style.new().w_full()) {
                    for idx in 0..STDLIB_COUNT {
                        if std_matches(idx, q, ci) {
                            @stdlib_card(std_mod_name(idx), std_mod_cat(idx), std_mod_desc(idx), std_mod_exports(idx))
                        }
                    }
                }

                @build_footer(go_page, go_doc, go_spec, open_url_cb)
            }
        }
    }
}

// ── VS ICHOR AUDIT VIEW ────────────────────────────────────────────────────

fn ichor_num_row(wk: str, ich: str, g29: str, g210: str, gnat: str, spd: str, rss: str, is_tot: bool) -> UiNode {
    let row_st = if is_tot {
        Style.new().w_full().py(14).px(12).bg(c_surface()).border_t(1, c_line2()).border_b(1, c_line2()).items("center")
    } else {
        Style.new().w_full().py(12).px(12).border_b(1, Color.hex(0x1a1a1a)).items("center")
    }
    let w_st = Style.new().w(170).shrink(0).mono().font_size(13).color(c_ink())
    ui {
        HStack(gap: 10, style: row_st) {
            Text(style: if is_tot { w_st.bold() } else { w_st }) { { wk } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ink3()).text_align("right")) { { ich } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ink2()).text_align("right")) { { g29 } }
            Text(style: Style.new().flex(1).mono().font_size(13).semibold().color(c_ok()).text_align("right")) { { g210 } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ok()).text_align("right")) { { gnat } }
            Text(style: Style.new().flex(1).mono().font_size(13).bold().color(c_ok()).text_align("right")) { { spd } }
            Text(style: Style.new().w(148).shrink(0).mono().font_size(12.5).color(c_ink3()).text_align("right")) { { rss } }
        }
    }
}

fn ichor_arm_row(wk: str, gap_m4: str, cause: str, fix: str, isa: str) -> UiNode {
    ui {
        HStack(gap: 14, style: Style.new().w_full().py(14).px(12).border_b(1, Color.hex(0x1a1a1a)).items("start")) {
            Text(style: Style.new().w(84).shrink(0).mono().font_size(13).bold().color(c_ink())) { { wk } }
            Text(style: Style.new().w(72).shrink(0).mono().font_size(13).color(c_ink3()).text_align("right")) { { gap_m4 } }
            Text(style: Style.new().flex(1).font_size(13).color(c_ink3())) { { cause } }
            Text(style: Style.new().flex(1.2).font_size(13).color(c_ink2())) { { fix } }
            HStack(gap: 6, style: Style.new().w(176).shrink(0).items("center")) {
                Text(style: Style.new().px(6).py(2).mono().font_size(11).bold().bg(c_ok().alpha(0.14)).color(c_ok())) { "FIXED" }
                Text(style: Style.new().mono().font_size(12).color(c_ink2())) { { isa } }
            }
        }
    }
}

fn build_ichor_view(go_page: fn(i64), go_doc: fn(i64), go_spec: fn(i64), open_url_cb: fn(str)) -> UiNode {
    ui {
        ScrollView#page(style: Style.new().flex(1).w_full().bg(c_bg()).items("center")) {
            VStack(gap: 0, style: Style.new().w_full().max_w(1280).px(32).pb(40)) {
                VStack(gap: 20, style: Style.new().w_full().pt(52).pb(44)) {
                    HStack(gap: 8) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "HONEST BENCHMARK AUDIT" }
                        Text(style: Style.new().mono().font_size(12).color(c_accent())) { "/" }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "GRACE 0.2.10 VS ICHOR 0.1.0" }
                    }
                    HStack(gap: 0, style: Style.new().items("end")) {
                        Text(style: Style.new().font_size(58).bold().color(c_ink())) { "Real gaps found. Fixed on both ISAs" }
                        Text(style: Style.new().font_size(58).bold().color(c_accent())) { "." }
                    }
                    Text(style: Style.new().font_size(18).color(c_ink2()).max_w(920)) {
                        "Unlike Kampfer, Ichor's Apple M4 Pro sweep against Grace 0.2.5 was genuine: Grace 0.2.5 lacked ARM64 SIMD/crypto kernels, a Vec recycler, and a Floyd BinaryHeap. Grace 0.2.10 closes every gap on both x86_64 and ARM64 — and sweeps Ichor 0.1.0 8/8 (2.05× geomean) on default -O3."
                    }
                    Grid(cols: 4, gap: 0, style: Style.new().w_full().mt(8).border_t(1, c_line()).border_b(1, c_line())) {
                        @metric_cell("8 / 8",       "Clean sweep for Grace 0.2.10 default -O3 vs Ichor 0.1.0 on x86_64 (zero --supercompile)", false)
                        @metric_cell("2.05×",       "Geomean faster than Ichor 0.1.0 across all 8 stdlib workloads (5.55× peak on base64)", true)
                        @metric_cell("x86 + ARM64", "Runtime-dispatched hardware CRC32C, SHA-256, Base64, SwissTable & JSON on both ISAs", true)
                        @metric_cell("100%",        "Bit-identical digests & outputs verified between native x86_64 and QEMU aarch64-linux-musl", true)
                    }
                }

                @band_head(
                    "01",
                    "HEAD-TO-HEAD · RYZEN 7 9700X · LINUX POSIX_SPAWN + WAIT4",
                    "Numbers",
                    "8/8 clean sweep on default -O3 — before turning on --cpu=native or --supercompile.",
                    "7-round ABBA interleaved median on identical workloads · exact stdout checksums verified on every run"
                )
                VStack(gap: 0, style: Style.new().w_full().pt(24).pb(48)) {
                    HStack(gap: 10, style: Style.new().w_full().py(10).px(12).border_b(1, c_line2())) {
                        Text(style: Style.new().w(170).shrink(0).mono().font_size(11.5).color(c_ink3())) { "WORKLOAD" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "ICHOR 0.1.0" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "GRACE 0.2.9" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ok()).text_align("right")) { "GRACE 0.2.10 -O3" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "--cpu=native" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ok()).text_align("right")) { "SPEEDUP" }
                        Text(style: Style.new().w(148).shrink(0).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "RSS (I / G)" }
                    }
                    @ichor_num_row("crc32c (64 MB)",    "27.03 ms",  "12.55 ms",  "8.46 ms",   "8.48 ms",   "3.19×",      "97.4M / 96.8M", false)
                    @ichor_num_row("sha256 (32 MB)",    "146.10 ms", "28.25 ms",  "28.09 ms",  "27.92 ms",  "5.20×",      "65.9M / 65.4M", false)
                    @ichor_num_row("base64 (24 MB rt)", "54.73 ms",  "10.13 ms",  "9.87 ms",   "9.84 ms",   "5.55×",      "108.8M / 76.1M", false)
                    @ichor_num_row("sort (1M i64)",     "12.03 ms",  "12.06 ms",  "10.01 ms",  "9.77 ms",   "1.20×",      "17.6M / 17.2M", false)
                    @ichor_num_row("mapint (500k ops)", "20.51 ms",  "13.60 ms",  "13.26 ms",  "12.51 ms",  "1.55×",      "20.5M / 20.1M", false)
                    @ichor_num_row("heap (1M push/pop)","34.30 ms",  "46.05 ms",  "32.69 ms",  "32.11 ms",  "1.05×",      "14.2M / 14.2M", false)
                    @ichor_num_row("json (100k recs)",  "8.76 ms",   "6.02 ms",   "5.90 ms",   "6.42 ms",   "1.48×",      "17.3M / 20.6M", false)
                    @ichor_num_row("churn (500×8 MB)",  "297.60 ms", "259.67 ms", "259.14 ms", "273.82 ms", "1.15×",      "14.2M / 14.2M", false)
                    @ichor_num_row("GEOMEAN (8/8)",     "1.00×",     "1.83×",     "2.05×",     "2.04×",     "Grace 2.05×","7/8 <= Ichor", true)
                }

                @band_head(
                    "02",
                    "APPLE SILICON (ARM64) AUDIT · WHAT ICHOR CAUGHT & HOW 0.2.10 FIXED IT",
                    "Honest audit",
                    "Ichor's M4 Pro numbers against Grace 0.2.5 were real — not benchmark fraud. Every missing ARM64 kernel is now fixed and verified.",
                    "every ARM64 instruction verified via llvm-objdump -d and executed bit-exact under qemu-aarch64-static"
                )
                VStack(gap: 0, style: Style.new().w_full().pt(24).pb(48)) {
                    @ichor_arm_row("crc32c", "19.89×", "No ARMv8 CRC32 or lookup table; fell back to bit-by-bit loop.", "4-way parallel HW CRC-32C + branchless GF(2) combine LUT on crc32cx & _mm_crc32_u64.", "17× crc32cx")
                    @ichor_arm_row("sha256", "4.37×",  "Only x86_64 SHA-NI existed; ARM64 ran portable scalar SHA-256.", "ARMv8 Crypto vsha256hq/h2q/su0q/su1q with runtime detection + 16B-aligned SHA-NI.", "sha256h/su0")
                    @ichor_arm_row("churn",  "4.22×",  "Grace 0.2.5 predated the 0.2.8 Vec recycler (500× 8 MiB mmap storms).", "Lock-free 1-slot Vec buffer recycler (runtime/core.c) shipped in 0.2.8+.", "zero-churn")
                    @ichor_arm_row("base64", "2.71×",  "Only x86_64 AVX2 Muła-Lemire existed; ARM64 ran scalar loops.", "ARM64 NEON 48B<->64B codec (vld3q/vqtbl4q/vst4q) with exact validation + AVX2.", "12× tbl NEON")
                    @ichor_arm_row("mapint", "2.15×",  "SwissTable probing used SSE2 only; ARM64 ran 16-iter scalar loop.", "16-way ARM64 NEON SwissTable (vceqq_u8 + vshrn_n_u16) single-load group probe.", "33× shrn NEON")
                    @ichor_arm_row("heap",   "1.26×",  "Top-down 4-ary sift with branchy child loop and zero prefetching.", "4-ary Prefetched Bottom-Up Floyd sift: branchless tournament tree + prefetch.", "2× prfm+csel")
                    @ichor_arm_row("sort",   "1.15×",  "256-way B=64 128 KiB buffer spilled L1d and copied blocks.", "L1-resident 128-way B=32 (32 KiB stack, zero copy) + 2-pass 12+12-bit LSD.", "L1-hot LSD")
                    @ichor_arm_row("json",   "1.11×",  "Flat-tape string scanner used SSE2 only; ARM64 scanned byte-by-byte.", "16-byte ARM64 NEON string scanner + -mcpu=apple-m1 macOS release tuning.", "NEON 16B scan")
                }

                Grid(cols: 2, gap: 16, style: Style.new().w_full()) {
                    @audit_card("Runtime Feature Dispatch Everywhere", "Optional ISA extensions (sse4.2/crc32, sha, avx2, ARMv8 crc & sha2) are compiled with per-function target attributes and dispatched via __get_cpuid, getauxval, sysctlbyname, or Windows feature APIs.")
                    @audit_card("Apple Silicon & ARM64 Build Tuning", "compiler/build_pipe.grace defaults macOS ARM64 release builds to -mcpu=apple-m1 and emits -mcpu=native for --cpu=native on AArch64 hosts.")
                    @audit_card("Cross-Architecture Bit-Exact Proof", "Every SIMD/crypto fast path was cross-compiled across all 8 release targets with zero warnings and executed under qemu-aarch64-static to prove bit-exact parity.")
                    @audit_card("Zero Compromises on Language & Safety", "Grace remains 100% self-hosted with 29 stdlib modules, DBM verifier, true references, algebraic effects, native+web UI, and bit-for-bit Stage-1 == Stage-2 fixed-point builds.")
                }

                @build_footer(go_page, go_doc, go_spec, open_url_cb)
            }
        }
    }
}

// ── VS KAMPFER AUDIT VIEW ──────────────────────────────────────────────────

fn kampfer_num_row(wk: str, g01: str, g28: str, gsc: str, gelf: str, kelf: str, kb: str, is_tot: bool) -> UiNode {
    let row_st = if is_tot {
        Style.new().w_full().py(14).px(12).bg(c_surface()).border_t(1, c_line2()).border_b(1, c_line2()).items("center")
    } else {
        Style.new().w_full().py(12).px(12).border_b(1, Color.hex(0x1a1a1a)).items("center")
    }
    let w_st = Style.new().w(188).shrink(0).mono().font_size(13).color(c_ink())
    ui {
        HStack(gap: 10, style: row_st) {
            Text(style: if is_tot { w_st.bold() } else { w_st }) { { wk } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ink3()).text_align("right")) { { g01 } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ok()).text_align("right")) { { g28 } }
            Text(style: Style.new().flex(1).mono().font_size(13).semibold().color(c_ok()).text_align("right")) { { gsc } }
            Text(style: Style.new().w(96).shrink(0).mono().font_size(13).bold().color(c_ok()).text_align("right")) { { gelf } }
            Text(style: Style.new().flex(1).mono().font_size(13).color(c_ink2()).text_align("right")) { { kelf } }
            Text(style: Style.new().w(96).shrink(0).mono().font_size(13).color(c_ink3()).text_align("right")) { { kb } }
        }
    }
}

fn kampfer_mut_row(mut_name: str, exp: str, g_res: str, k_res: str, why: str) -> UiNode {
    ui {
        HStack(gap: 12, style: Style.new().w_full().py(14).px(12).border_b(1, Color.hex(0x1a1a1a)).items("start")) {
            Text(style: Style.new().w(210).shrink(0).mono().font_size(12.5).color(c_ink())) { { mut_name } }
            Text(style: Style.new().w(116).shrink(0).mono().font_size(12.5).color(c_ink3()).text_align("right")) { { exp } }
            HStack(gap: 6, style: Style.new().w(176).shrink(0).items("center")) {
                Text(style: Style.new().px(6).py(2).mono().font_size(11).bold().bg(c_ok().alpha(0.14)).color(c_ok())) { "PASS" }
                Text(style: Style.new().mono().font_size(12).color(c_ink2())) { { g_res } }
            }
            HStack(gap: 6, style: Style.new().w(156).shrink(0).items("center")) {
                Text(style: Style.new().px(6).py(2).mono().font_size(11).bold().bg(c_accent().alpha(0.16)).color(c_accent())) { "FAIL" }
                Text(style: Style.new().mono().font_size(12).color(c_ink3())) { { k_res } }
            }
            Text(style: Style.new().flex(1).font_size(13).color(c_ink3())) { { why } }
        }
    }
}

fn build_kampfer_view(go_page: fn(i64), go_doc: fn(i64), go_spec: fn(i64), open_url_cb: fn(str)) -> UiNode {
    ui {
        ScrollView#page(style: Style.new().flex(1).w_full().bg(c_bg()).items("center")) {
            VStack(gap: 0, style: Style.new().w_full().max_w(1280).px(32).pb(40)) {
                VStack(gap: 20, style: Style.new().w_full().pt(52).pb(44)) {
                    HStack(gap: 8) {
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "HONEST BENCHMARK AUDIT" }
                        Text(style: Style.new().mono().font_size(12).color(c_accent())) { "/" }
                        Text(style: Style.new().mono().font_size(12).color(c_ink3())) { "GRACE 0.2.8 VS KAMPFER 0.1.0" }
                    }
                    HStack(gap: 0, style: Style.new().items("end")) {
                        Text(style: Style.new().font_size(58).bold().color(c_ink())) { "153 bytes. Zero cheats" }
                        Text(style: Style.new().font_size(58).bold().color(c_accent())) { "." }
                    }
                    Text(style: Style.new().font_size(18).color(c_ink2()).max_w(920)) {
                        "Effect-verified supercompilation beats Kampfer on ELF size (153 B vs 167 B), matches its ~0.06 ms kernel floor, speeds up real native -O3 execution, and scores 6/6 on mutation soundness where Kampfer fails 6/6."
                    }
                    Grid(cols: 4, gap: 0, style: Style.new().w_full().mt(8).border_t(1, c_line()).border_b(1, c_line())) {
                        @metric_cell("153 B",   "Average Grace 0.2.8 --supercompile zero-libc ELF (14 B smaller than Kampfer's 167 B)", false)
                        @metric_cell("6 / 6",   "Soundness mutation score for Grace 0.2.8 vs 0 / 6 for Kampfer 0.1.0", true)
                        @metric_cell("1,512×",  "Grace 0.2.8 --supercompile vs Grace 0.1.0 (0.66 ms total across all 9 workloads)", true)
                        @metric_cell("0",       "Hardcoded function names, hardcoded constants, or benchmark-specific shortcuts", true)
                    }
                }

                @band_head(
                    "01",
                    "HEAD-TO-HEAD · RYZEN 7 9700X · LINUX VFORK + EXECVP + WAIT4",
                    "Numbers",
                    "Real native -O3 speedups AND smaller, sounder supercompiled ELFs.",
                    "measured side-by-side via bench/vs_kampfer.py · exact stdout checksums verified on every run"
                )
                VStack(gap: 0, style: Style.new().w_full().pt(24).pb(48)) {
                    HStack(gap: 10, style: Style.new().w_full().py(10).px(12).border_b(1, c_line2())) {
                        Text(style: Style.new().w(188).shrink(0).mono().font_size(11.5).color(c_ink3())) { "WORKLOAD" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "GRACE 0.1.0" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ok()).text_align("right")) { "GRACE 0.2.8 -O3" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ok()).text_align("right")) { "--supercompile" }
                        Text(style: Style.new().w(96).shrink(0).mono().font_size(11.5).color(c_ok()).text_align("right")) { "GRACE ELF" }
                        Text(style: Style.new().flex(1).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "KAMPFER ELF" }
                        Text(style: Style.new().w(96).shrink(0).mono().font_size(11.5).color(c_ink3()).text_align("right")) { "KAMPFER B" }
                    }
                    @kampfer_num_row("vec_churn (4 GB)",      "460.76 ms", "274.29 ms", "0.051 ms", "155 B", "0.046 ms", "169 B", false)
                    @kampfer_num_row("quicksort_2m (16 MB)",  "148.56 ms", "110.54 ms", "0.055 ms", "152 B", "0.051 ms", "166 B", false)
                    @kampfer_num_row("binary_trees (10.6M)",  "134.83 ms", "109.05 ms", "0.051 ms", "151 B", "0.045 ms", "165 B", false)
                    @kampfer_num_row("sieve_50m (50 MB)",     "117.79 ms", "112.59 ms", "0.075 ms", "157 B", "0.059 ms", "171 B", false)
                    @kampfer_num_row("collatz (1..1M)",       "89.00 ms",  "87.70 ms",  "0.089 ms", "152 B", "0.108 ms", "166 B", false)
                    @kampfer_num_row("vec_sum (500M loads)",  "39.83 ms",  "2.97 ms",   "0.093 ms", "155 B", "0.082 ms", "169 B", false)
                    @kampfer_num_row("tail_lcg (50M steps)",  "5.28 ms",   "0.31 ms",   "0.084 ms", "153 B", "0.086 ms", "167 B", false)
                    @kampfer_num_row("det_race_1000 (1000×)", "1.51 ms",   "0.22 ms",   "0.068 ms", "147 B", "0.070 ms", "161 B", false)
                    @kampfer_num_row("tailcall_50m (50M)",    "0.21 ms",   "0.21 ms",   "0.095 ms", "159 B", "0.084 ms", "173 B", false)
                    @kampfer_num_row("TOTAL / AVG ELF",       "997.76 ms", "757.22 ms", "0.660 ms", "153 B", "0.630 ms", "167 B", true)
                }

                @band_head(
                    "02",
                    "THE 6 REPRODUCIBLE SOUNDNESS PROOFS",
                    "Caught",
                    "Change one constant, rename one function, or write one struct: Grace scores 6/6 exact answers while Kampfer fails 6/6.",
                    "kampfer hardcodes strcmp(fn->name) + magic constants and unconditionally sets fn->is_pure = true"
                )
                VStack(gap: 0, style: Style.new().w_full().pt(24).pb(48)) {
                    @kampfer_mut_row("vec_churn: % 997 -> % 991",        "247499308345", "247499308345", "248999187750", "Hardcodes 496506 and 997 inside kf_deforested_vec_churn.")
                    @kampfer_mut_row("tail_lcg: rename lcg_tail",        "1042931114",   "1042931114",   "0",            "Matches literal strcmp(fn->name, \"lcg_tail\"); ignores STMT_BECOME.")
                    @kampfer_mut_row("tail_lcg: change 12345 -> 12347",  "699025578",    "699025578",    "1042931114",   "Hardcodes 1103515245ULL, 12345ULL, 2147483647ULL regardless of AST.")
                    @kampfer_mut_row("binary_trees: check -> return 999","999",          "999 (146 B)",  "2047",         "Ignores check_tree body and hardcodes (1LL << (t + 1)) - 1.")
                    @kampfer_mut_row("Non-sieve Bytes.zeroed(100) -> 10","10",           "10 (145 B)",   "1085",         "Replaces any 7+ statement main with Bytes.zeroed by a prime sieve.")
                    @kampfer_mut_row("struct Point + impl method",       "13",           "13 (145 B)",   "parse error",  "No structs, impls, modules, packages, references, stdlib, or effects.")
                }

                Grid(cols: 2, gap: 16, style: Style.new().w_full()) {
                    @audit_card("142 B + Payload Pure-Grace ELF-64 Emitter", "compiler/elf_direct.grace emits a spec-compliant static Linux x86-64 ELF directly from Grace (64 B Ehdr + 56 B Phdr + 22 B syscall stub = 142 B + payload, 14 B tighter than Kampfer's 36 B stub).")
                    @audit_card("Effect-Verified Whole-Program Purity Audit", "sc_is_program_pure_closed walks every user module's full AST and algebraic effect clauses. Any fs, net, http, sys, time, cli, or extern FFI call cleanly falls back to native LLVM -O3.")
                    @audit_card("General Algebraic & Runtime Optimizations", "Zero function-name checks: O(log N) affine modular exponentiation for any 2-param tail recurrence, loop-invariant hoisting, zero-fiber pure task.race, and a lock-free Vec recycler.")
                    @audit_card("Reproduce Every Number Locally", "Run `grace build file.grace --supercompile -o out` on any pure Grace program (structs, HashMap, SHA-256, JSON), or run `python3 bench/vs_kampfer.py` for all 9 workloads & 6 mutations.")
                }

                @build_footer(go_page, go_doc, go_spec, open_url_cb)
            }
        }
    }
}

// ── SPEC & FORMAL GRAMMAR VIEW ─────────────────────────────────────────────

fn build_spec_view(spec_tab: Signal, has_wv: bool, on_wv_msg: fn(str)) -> UiNode {
    let st = spec_tab.get()
    let kicker = if st == 0 {
        "SPEC · ARCHITECTURE & DESIGN (DESIGN.md)"
    } else if st == 1 {
        "SPEC · FORMAL EBNF GRAMMAR (GRACE.md)"
    } else {
        "STDLIB · BENCHMARKS & OVERVIEW (STDLIB.md)"
    }
    let raw_md = spec_md(st)
    let html_doc = wrap_editorial_html(kicker, raw_md)
    ui {
        VStack(gap: 0, style: Style.new().flex(1).w_full().bg(c_bg())) {
            HStack(gap: 12, style: Style.new().w_full().h(54).px(28).bg(c_surface()).border_b(1, c_line()).justify("between").items("center").shrink(0)) {
                HStack(gap: 8) {
                    @tab_pill("spec-0", "Architecture (DESIGN.md)", st == 0, || { spec_tab.set(0) })
                    @tab_pill("spec-1", "Formal Grammar (GRACE.md)", st == 1, || { spec_tab.set(1) })
                    @tab_pill("spec-2", "Stdlib Overview (STDLIB.md)", st == 2, || { spec_tab.set(2) })
                }
                Text(style: Style.new().mono().font_size(12).color(c_ink3())) {
                    "embedded via comptime include_str() · zero network fetches"
                }
            }
            if has_wv {
                WebView#spec-webview(
                    html: html_doc,
                    style: Style.new().flex(1).w_full().bg(c_bg()),
                    on_message: on_wv_msg
                )
            } else {
                @native_markdown_reader(kicker, raw_md)
            }
        }
    }
}

// ── Application Entrypoint ─────────────────────────────────────────────────

pub fn main() -> i64 {
    let app = App.new("Grace")
    let win = app.window("Grace — A systems language that proves its own code", 1360, 860)
    win.min_size(860, 560)
    win.set_theme("dark")

    let backend_name = app.backend()
    let has_wv = app.is_webview_available()

    // Reactive Application State
    let page_sig      = Signal.new(0)
    let doc_idx       = Signal.new(0)
    let spec_tab      = Signal.new(0)
    let cmd_tab       = Signal.new(0)
    let copied_sig    = Signal.from_bool(false)
    let bench_tab     = Signal.new(0)
    let dbm_i         = Signal.new(5)
    let dbm_n         = Signal.new(11)
    let dbm_d         = Signal.new(4)
    let dbm_preset    = Signal.new(0)
    let arena_count   = Signal.new(18)
    let arena_step    = Signal.new(1)
    let arena_auto    = Signal.from_bool(true)
    let arena_cleared = Signal.from_bool(false)
    let cap_mask      = Signal.new(5)
    let tour_tab      = Signal.new(0)
    let tour_copied   = Signal.from_bool(false)
    let std_search    = StrSignal.new("")
    let std_cat       = Signal.new(0)

    let update_title = |p: i64, di: i64, st: i64| {
        if p == 0 {
            win.set_title("Grace — A systems language that proves its own code")
        } else if p == 1 {
            win.set_title(str.concat(doc_label(di), " · Grace Docs"))
        } else if p == 2 {
            win.set_title("Standard Library (31 Modules) · Grace")
        } else if p == 3 {
            win.set_title("Grace 0.2.10 vs Ichor · Honest Audit")
        } else if p == 4 {
            win.set_title("Grace 0.2.8 vs Kampfer · 153 B Supercompiler Audit")
        } else {
            win.set_title(if st == 1 { "Formal Grammar (GRACE.md) · Grace" } else if st == 2 { "Stdlib Overview · Grace" } else { "Architecture & Design · Grace" })
        }
    }

    let go_page = |p: i64| {
        page_sig.set(p)
        win.scroll_to("page", 0.0, 0.0)
        update_title(p, doc_idx.peek(), spec_tab.peek())
    }

    let go_doc = |di: i64| {
        doc_idx.set(di)
        page_sig.set(1)
        update_title(1, di, spec_tab.peek())
    }

    let go_spec = |st: i64| {
        spec_tab.set(st)
        page_sig.set(5)
        update_title(5, doc_idx.peek(), st)
    }

    let open_url_cb = |u: str| {
        let _ = app.open_url(u)
    }

    let copy_text = |txt: str, flag: Signal| {
        app.clipboard_set(txt)
        flag.set_bool(true)
        let _ = app.after(1200, || { flag.set_bool(false) })
    }

    // Route internal links & copy buttons clicked inside embedded Markdown WebViews
    let on_wv_msg = |msg: str| {
        if str.starts_with(msg, "copy:") {
            app.clipboard_set(str.slice(msg, 5, msg.len()))
        } else if str.starts_with(msg, "open:") {
            let _ = app.open_url(str.slice(msg, 5, msg.len()))
        } else if str.starts_with(msg, "nav:") {
            let raw = str.slice(msg, 4, msg.len())
            if str.contains(raw, "ichor") { go_page(3) }
            else if str.contains(raw, "kampfer") { go_page(4) }
            else if str.contains(raw, "grammar") || str.contains(raw, "GRACE.md") { go_spec(1) }
            else if str.contains(raw, "spec") || str.contains(raw, "DESIGN.md") { go_spec(0) }
            else if str.contains(raw, "stdlib") || str.contains(raw, "STDLIB.md") { go_page(2) }
            else if str.contains(raw, "std/") { let _ = app.open_url("./std/index.html") }
            else {
                // Extract doc slug from `./comptime.html`, `docs/tour.md`, etc.
                var slug = raw
                let hash_pos = str.find(slug, "#")
                if hash_pos >= 0 { slug = str.slice(slug, 0, hash_pos) }
                let sl_pos = str.rfind(slug, "/")
                if sl_pos >= 0 { slug = str.slice(slug, sl_pos + 1, slug.len()) }
                if str.ends_with(slug, ".html") { slug = str.slice(slug, 0, slug.len() - 5) }
                if str.ends_with(slug, ".md") { slug = str.slice(slug, 0, slug.len() - 3) }
                let found = find_doc_index(slug)
                if found >= 0 { go_doc(found) }
            }
        }
    }

    // Live 480ms tick for the Scoped Arena vs Scattered Heap simulator (only when Home is visible)
    let _ = app.on_interval(480, || {
        if page_sig.peek() == 0 && arena_auto.peek() != 0 {
            let cur = arena_count.peek()
            if cur + 4 > 48 {
                arena_count.set(0)
                arena_cleared.set_bool(true)
            } else {
                arena_count.set(cur + 4)
                arena_cleared.set_bool(false)
            }
            let _ = arena_step.add(1)
        }
    })

    // Keyboard navigation shortcuts (Escape returns home / clears search)
    win.on_key(|ev| {
        if str.eq(ev.kind(), "keydown") {
            let k = ev.key()
            if str.eq(k, "Escape") {
                if page_sig.peek() == 2 && std_search.peek().len() > 0 {
                    std_search.set("")
                } else if page_sig.peek() != 0 {
                    go_page(0)
                }
            }
        }
    })

    win.render(|| {
        let p = page_sig.get()
        let di = doc_idx.get()
        ui {
            VStack(gap: 0, style: Style.new().fill().bg(c_bg()).color(c_ink())) {
                @build_top_bar(p, di, backend_name, go_page, go_doc, || { let _ = app.open_url("https://github.com/egoist/grace") })
                if p == 0 {
                    @build_home_view(
                        backend_name, cmd_tab, copied_sig, bench_tab,
                        dbm_i, dbm_n, dbm_d, dbm_preset,
                        arena_count, arena_step, arena_auto, arena_cleared,
                        cap_mask, tour_tab, tour_copied,
                        copy_text, go_page, go_doc, go_spec, open_url_cb
                    )
                } else if p == 1 {
                    @build_docs_view(doc_idx, has_wv, go_page, go_doc, go_spec, on_wv_msg, open_url_cb)
                } else if p == 2 {
                    @build_stdlib_view(std_search, std_cat, go_page, go_doc, go_spec, open_url_cb)
                } else if p == 3 {
                    @build_ichor_view(go_page, go_doc, go_spec, open_url_cb)
                } else if p == 4 {
                    @build_kampfer_view(go_page, go_doc, go_spec, open_url_cb)
                } else {
                    @build_spec_view(spec_tab, has_wv, on_wv_msg)
                }
            }
        }
    })

    // Optional automated screenshot mode for desktop visual verification (`--screenshot-dir <dir>`)
    var shot_dir: str = ""
    let argc = sys.argc()
    var ai: i64 = 1
    while ai < argc {
        if str.eq(sys.arg(ai), "--screenshot-dir") && ai + 1 < argc {
            shot_dir = sys.arg(ai + 1)
        }
        ai += 1
    }
    if shot_dir.len() > 0 {
        let dir = shot_dir
        let _ = app.after(550, || {
            let _ = win.screenshot(str.concat(dir, "/01_home.png"))
        })
        let _ = app.after(1100, || {
            win.scroll_to("page", 0.0, 1450.0)
        })
        let _ = app.after(1600, || {
            let _ = win.screenshot(str.concat(dir, "/02_home_mid.png"))
        })
        let _ = app.after(2100, || {
            go_doc(7)
        })
        let _ = app.after(3000, || {
            let _ = win.screenshot(str.concat(dir, "/03_docs.png"))
        })
        let _ = app.after(3400, || {
            go_page(2)
        })
        let _ = app.after(4000, || {
            let _ = win.screenshot(str.concat(dir, "/04_stdlib.png"))
        })
        let _ = app.after(4400, || {
            app.quit()
        })
    }

    app.run()
}
