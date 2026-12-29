// Grace Native UI Browser Host Runtime (`--target web`)
// Zero dependencies, ~7 KB, drives real DOM + HiDPI Canvas2D + `<iframe>` WebView IPC from WASM.
(function () {
  "use strict";

  const SANS = "-apple-system, BlinkMacSystemFont, 'Inter', 'Segoe UI', Roboto, Helvetica, Arial, sans-serif";
  const MONO = "ui-monospace, 'SFMono-Regular', 'JetBrains Mono', Menlo, Consolas, monospace";

  const K_BOX = 0, K_TEXT = 1, K_BUTTON = 2, K_SCROLL = 3, K_INPUT = 4, K_TEXTAREA = 5;
  const K_CHECKBOX = 6, K_SWITCH = 7, K_SLIDER = 8, K_PROGRESS = 9, K_IMAGE = 10;
  const K_CANVAS = 11, K_WEBVIEW = 12, K_DIVIDER = 13;

  const td = new TextDecoder("utf-8");
  const te = new TextEncoder();

  const measureCanvas = document.createElement("canvas");
  const measureCtx = measureCanvas.getContext("2d");
  const measureCache = new Map();

  let wasm = null;
  let mem = null;
  let rootHost = null;
  let rafId = 0;
  let lastTs = 0;
  let currentDark = 1;
  const nodes = new Map(); // uidKey ("hi:lo") -> record
  const timers = new Map(); // id -> { handle, repeating }

  function uidKey(lo, hi) { return hi + ":" + lo; }

  function rgbaCss(r, g, b, a) {
    if (a <= 0.001) return "transparent";
    const rr = Math.round(Math.max(0, Math.min(1, r)) * 255);
    const gg = Math.round(Math.max(0, Math.min(1, g)) * 255);
    const bb = Math.round(Math.max(0, Math.min(1, b)) * 255);
    if (a >= 0.999) return "rgb(" + rr + "," + gg + "," + bb + ")";
    return "rgba(" + rr + "," + gg + "," + bb + "," + a.toFixed(3) + ")";
  }

  function readStr(ptr, len) {
    if (!len) return "";
    return td.decode(new Uint8Array(mem.buffer, ptr, len));
  }

  function passStr(str, fn) {
    const bytes = te.encode(str);
    const ptr = wasm.grace_web_alloc(bytes.length || 1);
    if (bytes.length) new Uint8Array(mem.buffer, ptr, bytes.length).set(bytes);
    try {
      return fn(ptr, bytes.length);
    } finally {
      wasm.grace_web_free(ptr);
    }
  }

  function measureText(text, fontSize, weight, mono, maxW) {
    const lhMul = fontSize >= 48 ? 1.04 : 1.35;
    if (!text) return [0, fontSize * lhMul];
    const cacheKey = weight + "|" + fontSize + "|" + mono + "|" + Math.round(maxW) + "|" + text;
    const hit = measureCache.get(cacheKey);
    if (hit) return hit;

    const fam = mono ? MONO : SANS;
    measureCtx.font = weight + " " + fontSize + "px " + fam;
    const lineH = fontSize * lhMul;
    const rawLines = text.split("\n");
    let maxLineW = 0;
    let totalLines = 0;

    for (let li = 0; li < rawLines.length; li++) {
      const line = rawLines[li];
      if (!line) { totalLines++; continue; }
      const fullW = measureCtx.measureText(line).width;
      if (maxW <= 0 || fullW <= maxW + 0.5) {
        if (fullW > maxLineW) maxLineW = fullW;
        totalLines++;
        continue;
      }
      // Word-wrap with character fallback
      const words = line.split(" ");
      let cur = "";
      let curW = 0;
      for (let wi = 0; wi < words.length; wi++) {
        const word = words[wi];
        const piece = cur ? (" " + word) : word;
        const pw = measureCtx.measureText(piece).width;
        if (cur && curW + pw > maxW + 0.5) {
          if (curW > maxLineW) maxLineW = curW;
          totalLines++;
          cur = word;
          curW = measureCtx.measureText(word).width;
        } else {
          cur += piece;
          curW += pw;
        }
      }
      if (curW > maxLineW) maxLineW = curW;
      totalLines++;
    }

    const res = [Math.ceil(maxLineW) + 1.5, Math.max(1, totalLines) * lineH];
    if (measureCache.size > 4096) measureCache.clear();
    measureCache.set(cacheKey, res);
    return res;
  }

  function injectWebViewBridge(html, lo, hi) {
    const key = uidKey(lo, hi);
    const bridge = "<script>(function(){const k=" + JSON.stringify(key) +
      ";window.grace={postMessage:function(m){window.parent.postMessage({__grace_wv:k,msg:String(m)},'*');}};})();<\/script>";
    const hiIdx = html.toLowerCase().indexOf("</head>");
    if (hiIdx >= 0) return html.slice(0, hiIdx) + bridge + html.slice(hiIdx);
    return bridge + html;
  }

  function drawRoundedRectPath(ctx, x, y, w, h, r) {
    const rr = Math.max(0, Math.min(r, w * 0.5, h * 0.5));
    ctx.beginPath();
    if (ctx.roundRect) {
      ctx.roundRect(x, y, w, h, rr);
    } else {
      ctx.moveTo(x + rr, y);
      ctx.arcTo(x + w, y, x + w, y + h, rr);
      ctx.arcTo(x + w, y + h, x, y + h, rr);
      ctx.arcTo(x, y + h, x, y, rr);
      ctx.arcTo(x, y, x + w, y, rr);
      ctx.closePath();
    }
  }

  function paintCanvas(canvas, w, h, cmds) {
    const dpr = window.devicePixelRatio || 1;
    const pw = Math.max(1, Math.round(w * dpr));
    const ph = Math.max(1, Math.round(h * dpr));
    if (canvas.width !== pw || canvas.height !== ph) {
      canvas.width = pw;
      canvas.height = ph;
    }
    const ctx = canvas.getContext("2d");
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    ctx.clearRect(0, 0, w, h);

    for (let i = 0; i < cmds.length; i++) {
      const c = cmds[i];
      switch (c.op) {
        case 0: // CLEAR
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.fillRect(0, 0, w, h);
          break;
        case 1: // FILL_RECT
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.fillRect(c.a, c.b, c.c, c.d);
          break;
        case 2: // STROKE_RECT
          ctx.strokeStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.lineWidth = c.e;
          ctx.strokeRect(c.a, c.b, c.c, c.d);
          break;
        case 3: // FILL_RRECT
          drawRoundedRectPath(ctx, c.a, c.b, c.c, c.d, c.e);
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.fill();
          break;
        case 4: // STROKE_RRECT
          drawRoundedRectPath(ctx, c.a, c.b, c.c, c.d, c.e);
          ctx.strokeStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.lineWidth = c.f;
          ctx.stroke();
          break;
        case 5: // FILL_CIRCLE
          ctx.beginPath();
          ctx.arc(c.a, c.b, Math.max(0, c.c), 0, Math.PI * 2);
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.fill();
          break;
        case 6: // STROKE_CIRCLE
          ctx.beginPath();
          ctx.arc(c.a, c.b, Math.max(0, c.c), 0, Math.PI * 2);
          ctx.strokeStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.lineWidth = c.d;
          ctx.stroke();
          break;
        case 7: // LINE
          ctx.beginPath();
          ctx.moveTo(c.a, c.b);
          ctx.lineTo(c.c, c.d);
          ctx.strokeStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.lineWidth = c.e;
          ctx.stroke();
          break;
        case 8: { // FILL_GRAD_RECT
          const rad = (c.f - 90) * Math.PI / 180;
          const dx = Math.cos(rad), dy = Math.sin(rad);
          const cx = c.a + c.c * 0.5, cy = c.b + c.d * 0.5;
          const half = (Math.abs(dx) * c.c + Math.abs(dy) * c.d) * 0.5;
          const g = ctx.createLinearGradient(cx - dx * half, cy - dy * half, cx + dx * half, cy + dy * half);
          g.addColorStop(0, rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]));
          g.addColorStop(1, rgbaCss(c.c2[0], c.c2[1], c.c2[2], c.c2[3]));
          drawRoundedRectPath(ctx, c.a, c.b, c.c, c.d, c.e);
          ctx.fillStyle = g;
          ctx.fill();
          break;
        }
        case 9: // FILL_TEXT
          ctx.font = "500 " + c.c + "px " + SANS;
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.textBaseline = "top";
          ctx.fillText(c.text || "", c.a, c.b);
          break;
        case 10: ctx.beginPath(); break;
        case 11: ctx.moveTo(c.a, c.b); break;
        case 12: ctx.lineTo(c.a, c.b); break;
        case 13: ctx.closePath(); break;
        case 14:
          ctx.fillStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.fill();
          break;
        case 15:
          ctx.strokeStyle = rgbaCss(c.c1[0], c.c1[1], c.c1[2], c.c1[3]);
          ctx.lineWidth = c.a;
          ctx.lineJoin = "round";
          ctx.lineCap = "round";
          ctx.stroke();
          break;
        case 16: ctx.save(); break;
        case 17: ctx.restore(); break;
        case 18: ctx.translate(c.a, c.b); break;
        case 19: ctx.scale(c.a, c.b); break;
        case 20: ctx.rotate(c.a); break;
      }
    }
  }

  function createDomRecord(lo, hi, kind) {
    let el;
    const rec = { lo, hi, kind, el: null, seenGen: 0, bt: 0, bl: 0, htmlKey: null, urlKey: null };

    if (kind === K_BUTTON) {
      el = document.createElement("button");
      el.type = "button";
    } else if (kind === K_INPUT) {
      el = document.createElement("input");
      el.dataset.graceNativeInput = "1";
      el.addEventListener("input", () => {
        passStr(el.value, (p, n) => wasm.grace_web_input(lo, hi, p, n));
      });
      el.addEventListener("keydown", (e) => {
        if (e.key === "Enter") {
          e.preventDefault();
          wasm.grace_web_submit(lo, hi);
        }
      });
      el.addEventListener("focus", () => wasm.grace_web_focus(lo, hi, 1));
      el.addEventListener("blur", () => wasm.grace_web_focus(lo, hi, 0));
    } else if (kind === K_TEXTAREA) {
      el = document.createElement("textarea");
      el.dataset.graceNativeInput = "1";
      el.addEventListener("input", () => {
        passStr(el.value, (p, n) => wasm.grace_web_input(lo, hi, p, n));
      });
      el.addEventListener("focus", () => wasm.grace_web_focus(lo, hi, 1));
      el.addEventListener("blur", () => wasm.grace_web_focus(lo, hi, 0));
    } else if (kind === K_IMAGE) {
      el = document.createElement("img");
    } else if (kind === K_CANVAS) {
      el = document.createElement("canvas");
    } else if (kind === K_WEBVIEW) {
      el = document.createElement("iframe");
      el.dataset.graceNativeWebview = "1";
      el.setAttribute("sandbox", "allow-scripts allow-same-origin allow-forms allow-popups allow-popups-to-escape-sandbox");
    } else {
      el = document.createElement("div");
    }

    el.style.position = "absolute";
    el.style.boxSizing = "border-box";
    el.style.margin = "0";
    el.style.fontFamily = SANS;

    if (kind === K_BUTTON) {
      el.style.border = "0";
      el.style.outline = "none";
      el.style.background = "transparent";
      el.style.display = "flex";
      el.style.alignItems = "center";
      el.style.userSelect = "none";
      el.style.webkitUserSelect = "none";
    } else if (kind === K_INPUT || kind === K_TEXTAREA) {
      el.style.outline = "none";
      el.style.resize = "none";
      el.style.appearance = "none";
    } else if (kind === K_SCROLL) {
      const spacer = document.createElement("div");
      spacer.style.position = "absolute";
      spacer.style.left = "0";
      spacer.style.top = "0";
      spacer.style.width = "1px";
      spacer.style.height = "1px";
      spacer.style.pointerEvents = "none";
      el.appendChild(spacer);
      rec.spacer = spacer;
      el.addEventListener("scroll", () => {
        wasm.grace_web_scroll(lo, hi, el.scrollLeft, el.scrollTop);
      }, { passive: true });
    } else if (kind === K_SWITCH) {
      el.setAttribute("role", "switch");
      const knob = document.createElement("div");
      knob.style.position = "absolute";
      knob.style.borderRadius = "9999px";
      knob.style.background = "#ffffff";
      knob.style.boxShadow = "0 1px 3px rgba(0,0,0,0.32)";
      knob.style.pointerEvents = "none";
      el.appendChild(knob);
      rec.knob = knob;
    } else if (kind === K_CHECKBOX) {
      el.setAttribute("role", "checkbox");
      el.style.display = "flex";
      el.style.alignItems = "center";
      el.style.justifyContent = "center";
      el.innerHTML = "<svg width='12' height='12' viewBox='0 0 12 12' fill='none' style='pointer-events:none;opacity:0'><path d='M2.2 6.3L4.8 8.8L9.8 3.2' stroke='#fff' stroke-width='2' stroke-linecap='round' stroke-linejoin='round'/></svg>";
      rec.checkSvg = el.firstChild;
    } else if (kind === K_SLIDER) {
      const track = document.createElement("div");
      track.style.position = "absolute";
      track.style.left = "8px";
      track.style.right = "8px";
      track.style.height = "4px";
      track.style.borderRadius = "9999px";
      track.style.pointerEvents = "none";
      const fill = document.createElement("div");
      fill.style.position = "absolute";
      fill.style.left = "0";
      fill.style.top = "0";
      fill.style.height = "4px";
      fill.style.borderRadius = "9999px";
      fill.style.background = "#6366f1";
      track.appendChild(fill);
      const thumb = document.createElement("div");
      thumb.style.position = "absolute";
      thumb.style.width = "16px";
      thumb.style.height = "16px";
      thumb.style.borderRadius = "9999px";
      thumb.style.background = "#ffffff";
      thumb.style.border = "1.5px solid #6366f1";
      thumb.style.boxShadow = "0 1px 4px rgba(0,0,0,0.28)";
      thumb.style.pointerEvents = "none";
      el.appendChild(track);
      el.appendChild(thumb);
      rec.track = track;
      rec.fill = fill;
      rec.thumb = thumb;
    } else if (kind === K_PROGRESS) {
      el.style.overflow = "hidden";
      const fill = document.createElement("div");
      fill.style.position = "absolute";
      fill.style.left = "0";
      fill.style.top = "0";
      fill.style.height = "100%";
      fill.style.borderRadius = "9999px";
      fill.style.pointerEvents = "none";
      el.appendChild(fill);
      rec.fill = fill;
    } else if (kind === K_WEBVIEW) {
      el.style.border = "0";
      el.style.display = "block";
    } else if (kind === K_DIVIDER) {
      el.setAttribute("role", "separator");
    } else if (kind === K_IMAGE) {
      el.style.objectFit = "cover";
      el.style.display = "block";
    }

    rec.el = el;
    return rec;
  }

  function flushBinary(ptr, len) {
    const dv = new DataView(mem.buffer, ptr, len);
    const bytes = new Uint8Array(mem.buffer, ptr, len);
    let off = 0;

    const u8 = () => bytes[off++];
    const u32 = () => { const v = dv.getUint32(off, true); off += 4; return v; };
    const i32 = () => { const v = dv.getInt32(off, true); off += 4; return v; };
    const f32 = () => { const v = dv.getFloat32(off, true); off += 4; return v; };
    const str = () => {
      const n = u32();
      if (!n) return "";
      const s = td.decode(bytes.subarray(off, off + n));
      off += n;
      return s;
    };

    const frameGen = u32();
    const rootLo = u32(), rootHi = u32();
    currentDark = u8();
    off += 3;

    const rootKey = uidKey(rootLo, rootHi);

    while (off < len) {
      const op = u8();
      if (op === 0) break;
      if (op !== 1) break;

      const lo = u32(), hi = u32();
      const plo = u32(), phi = u32();
      const childIdx = u32();
      const kind = u8();
      const flags = u8();
      const flags2 = u8();
      const alignPack = u8();
      const zIndex = i32();
      const fontWeight = i32();

      const x = f32(), y = f32(), w = f32(), h = f32();
      const cw = f32(), ch = f32();
      const scrollX = f32(), scrollY = f32();
      const scrollGen = u32();
      const pt = f32(), pr = f32(), pb = f32(), pl = f32();
      const bt = f32(), br = f32(), bb = f32(), bl = f32();
      const bgR = f32(), bgG = f32(), bgB = f32(), bgA = f32();
      const bdR = f32(), bdG = f32(), bdB = f32(), bdA = f32();
      const fgR = f32(), fgG = f32(), fgB = f32(), fgA = f32();
      const gfR = f32(), gfG = f32(), gfB = f32(), gfA = f32();
      const gtR = f32(), gtG = f32(), gtB = f32(), gtA = f32();
      const gradAngle = f32();
      const shX = f32(), shY = f32(), shBlur = f32();
      const shR = f32(), shG = f32(), shB = f32(), shA = f32();
      const opacity = f32(), scale = f32(), tx = f32(), ty = f32(), rot = f32();
      const radius = f32(), thumbVal = f32(), fontSize = f32();

      const id = str();
      const text = str();
      const value = str();
      const placeholder = str();
      const url = str();
      const html = str();
      const src = str();
      const ariaLabel = str();

      let canvasCmds = null;
      if (kind === K_CANVAS) {
        const cn = u32();
        canvasCmds = new Array(cn);
        for (let ci = 0; ci < cn; ci++) {
          const cop = u8();
          const a = f32(), b = f32(), c = f32(), d = f32(), e = f32(), f = f32();
          const c1 = [f32(), f32(), f32(), f32()];
          const c2 = [f32(), f32(), f32(), f32()];
          const ctext = str();
          canvasCmds[ci] = { op: cop, a, b, c, d, e, f, c1, c2, text: ctext };
        }
      }

      const key = uidKey(lo, hi);
      let rec = nodes.get(key);
      if (!rec || rec.kind !== kind) {
        if (rec && rec.el.parentNode) rec.el.parentNode.removeChild(rec.el);
        rec = createDomRecord(lo, hi, kind);
        nodes.set(key, rec);
      }
      rec.seenGen = frameGen;
      rec.bt = bt;
      rec.bl = bl;
      rec.br = br;
      rec.bb = bb;

      const el = rec.el;
      if (id) el.id = id;
      if (ariaLabel) el.setAttribute("aria-label", ariaLabel);

      // Mount into parent DOM element
      const isRoot = (plo === 0 && phi === 0) || key === rootKey;
      const parentRec = isRoot ? null : nodes.get(uidKey(plo, phi));
      const parentDom = isRoot ? rootHost : (parentRec ? parentRec.el : rootHost);

      const pbt = parentRec ? parentRec.bt : 0;
      const pbl = parentRec ? parentRec.bl : 0;
      const pbr = parentRec ? parentRec.br : 0;
      const pbb = parentRec ? parentRec.bb : 0;

      // Keep WebView cleanly inset inside parent border so parent's 1px rounded outline stays crisp!
      let leftPx = x - pbl;
      let topPx = y - pbt;
      let widthPx = w;
      let heightPx = h;
      if (kind === K_WEBVIEW && parentRec && (pbt > 0 || pbr > 0 || pbb > 0 || pbl > 0)) {
        leftPx = Math.max(0, x - pbl);
        topPx = Math.max(0, y - pbt);
        widthPx = Math.max(0, w - pbl - pbr);
        heightPx = Math.max(0, h - pbt - pbb);
      }

      const domIdxOffset = (parentRec && parentRec.spacer) ? 1 : 0;
      const targetIdx = childIdx + domIdxOffset;
      if (el.parentNode !== parentDom || parentDom.children[targetIdx] !== el) {
        const ref = parentDom.children[targetIdx] || null;
        parentDom.insertBefore(el, ref);
      }

      const disabled = (flags & 1) !== 0;
      const checked = (flags & 2) !== 0;
      const isPassword = (flags & 4) !== 0;
      const radiusFull = (flags & 8) !== 0;
      const hasGrad = (flags & 16) !== 0;
      const hasShadow = (flags & 32) !== 0;
      const cursorPtr = (flags & 64) !== 0;
      const ptrNone = (flags & 128) !== 0;

      const fontMono = (flags2 & 1) !== 0;
      const truncate = (flags2 & 2) !== 0;
      const displayNone = (flags2 & 4) !== 0;
      const ovXHidden = (flags2 & 16) !== 0, ovXScroll = (flags2 & 32) !== 0;
      const ovYHidden = (flags2 & 64) !== 0, ovYScroll = (flags2 & 128) !== 0;

      const textAlign = alignPack & 3;
      const justify = (alignPack >> 2) & 7;

      const s = el.style;
      s.display = displayNone ? "none" : (kind === K_BUTTON || kind === K_CHECKBOX ? "flex" : "block");
      s.left = leftPx + "px";
      s.top = topPx + "px";
      s.width = widthPx + "px";
      s.height = heightPx + "px";
      s.zIndex = zIndex !== 0 ? String(zIndex) : "";
      s.opacity = opacity < 0.999 ? opacity.toFixed(3) : "";
      s.cursor = disabled ? "not-allowed" : (cursorPtr ? "pointer" : "");
      s.pointerEvents = ptrNone ? "none" : "";

      if (scale !== 1 || tx !== 0 || ty !== 0 || rot !== 0) {
        s.transform = "translate(" + tx.toFixed(2) + "px," + ty.toFixed(2) + "px) scale(" +
          scale.toFixed(4) + ") rotate(" + rot.toFixed(2) + "deg)";
      } else {
        s.transform = "";
      }

      const radCss = radiusFull ? "9999px" : (radius > 0 ? radius.toFixed(1) + "px" : "0px");
      s.borderRadius = radCss;

      // Overflow
      if (kind === K_SCROLL) {
        s.overflowX = ovXScroll ? "auto" : "hidden";
        s.overflowY = "auto";
        if (rec.spacer) {
          rec.spacer.style.width = Math.max(1, cw) + "px";
          rec.spacer.style.height = Math.max(1, ch) + "px";
        }
        if (rec.scrollGen !== scrollGen) {
          rec.scrollGen = scrollGen;
          el.scrollLeft = scrollX;
          el.scrollTop = scrollY;
        }
      } else if (kind !== K_PROGRESS) {
        s.overflowX = ovXScroll ? "auto" : (ovXHidden ? "hidden" : "");
        s.overflowY = ovYScroll ? "auto" : (ovYHidden ? "hidden" : "");
      }

      // Background
      if (kind === K_SWITCH) {
        const t = Math.max(0, Math.min(1, thumbVal));
        const offR = currentDark ? 63 : 212, offG = currentDark ? 63 : 212, offB = currentDark ? 70 : 216;
        const r = Math.round(offR + (99 - offR) * t);
        const g = Math.round(offG + (102 - offG) * t);
        const b = Math.round(offB + (241 - offB) * t);
        s.background = "rgb(" + r + "," + g + "," + b + ")";
        el.setAttribute("aria-checked", checked ? "true" : "false");
        const knobSz = Math.max(12, h - 4);
        const kx = 2 + t * Math.max(0, w - knobSz - 4);
        rec.knob.style.width = knobSz + "px";
        rec.knob.style.height = knobSz + "px";
        rec.knob.style.top = ((h - knobSz) * 0.5) + "px";
        rec.knob.style.left = kx.toFixed(2) + "px";
      } else if (kind === K_CHECKBOX) {
        const t = Math.max(0, Math.min(1, thumbVal));
        el.setAttribute("aria-checked", checked ? "true" : "false");
        if (t > 0.05) {
          s.background = "rgba(99,102,241," + t.toFixed(3) + ")";
          s.border = "1.5px solid #6366f1";
        } else {
          s.background = "transparent";
          s.border = "1.5px solid " + (currentDark ? "#52525b" : "#a1a1aa");
        }
        rec.checkSvg.style.opacity = t > 0.35 ? "1" : "0";
      } else if (kind === K_SLIDER) {
        const t = Math.max(0, Math.min(1, thumbVal));
        const fillCol = (fgA > 0.001 && (fgR !== 1 || fgG !== 1 || fgB !== 1)) ? rgbaCss(fgR, fgG, fgB, fgA) : "#6366f1";
        s.background = "transparent";
        rec.track.style.top = ((h - 4) * 0.5) + "px";
        rec.track.style.background = currentDark ? "#27272a" : "#e4e4e7";
        rec.fill.style.background = fillCol;
        rec.fill.style.width = (t * 100).toFixed(2) + "%";
        const span = Math.max(1, w - 16);
        rec.thumb.style.borderColor = fillCol;
        rec.thumb.style.top = ((h - 16) * 0.5) + "px";
        rec.thumb.style.left = (8 + t * span - 8).toFixed(2) + "px";
      } else if (kind === K_PROGRESS) {
        const t = Math.max(0, Math.min(1, thumbVal));
        s.background = bgA > 0.001 ? rgbaCss(bgR, bgG, bgB, bgA) : (currentDark ? "#27272a" : "#e4e4e7");
        const fillCol = (fgA > 0.001 && (fgR !== 1 || fgG !== 1 || fgB !== 1)) ? rgbaCss(fgR, fgG, fgB, fgA) : "#6366f1";
        rec.fill.style.background = fillCol;
        rec.fill.style.borderRadius = radCss;
        rec.fill.style.width = (t * 100).toFixed(2) + "%";
      } else if (kind !== K_CANVAS && kind !== K_WEBVIEW && kind !== K_IMAGE) {
        if (hasGrad) {
          s.background = "linear-gradient(" + gradAngle.toFixed(1) + "deg, " +
            rgbaCss(gfR, gfG, gfB, gfA) + ", " + rgbaCss(gtR, gtG, gtB, gtA) + ")";
        } else {
          s.background = rgbaCss(bgR, bgG, bgB, bgA);
        }
      }

      // Borders (for elements other than checkbox/switch/slider which draw their own)
      if (kind !== K_CHECKBOX && kind !== K_SWITCH && kind !== K_SLIDER) {
        if (bt > 0 || br > 0 || bb > 0 || bl > 0) {
          const bcol = bdA > 0.001 ? rgbaCss(bdR, bdG, bdB, bdA) : (currentDark ? "#27272a" : "#e4e4e7");
          s.borderTop = bt > 0 ? (bt + "px solid " + bcol) : "0";
          s.borderRight = br > 0 ? (br + "px solid " + bcol) : "0";
          s.borderBottom = bb > 0 ? (bb + "px solid " + bcol) : "0";
          s.borderLeft = bl > 0 ? (bl + "px solid " + bcol) : "0";
        } else {
          s.border = "0";
        }
      }

      // Shadow
      if (hasShadow && shA > 0.001) {
        s.boxShadow = shX.toFixed(1) + "px " + shY.toFixed(1) + "px " + shBlur.toFixed(1) + "px " +
          rgbaCss(shR, shG, shB, shA);
      } else {
        s.boxShadow = "";
      }

      // Typography & Kind-specific content
      if (kind === K_TEXT || kind === K_BUTTON || kind === K_INPUT || kind === K_TEXTAREA) {
        s.color = rgbaCss(fgR, fgG, fgB, fgA);
        s.fontSize = fontSize + "px";
        s.fontWeight = String(fontWeight || 400);
        s.fontFamily = fontMono ? MONO : SANS;
        s.lineHeight = fontSize >= 48 ? "1.04" : "1.35";
        s.padding = pt + "px " + pr + "px " + pb + "px " + pl + "px";
        s.textAlign = textAlign === 1 ? "center" : (textAlign === 2 ? "right" : "left");
      }

      if (kind === K_TEXT) {
        if (el.textContent !== text) el.textContent = text;
        if (truncate) {
          s.whiteSpace = "nowrap";
          s.overflow = "hidden";
          s.textOverflow = "ellipsis";
        } else {
          s.whiteSpace = "pre-wrap";
          s.wordBreak = "break-word";
        }
      } else if (kind === K_BUTTON) {
        el.disabled = disabled;
        s.justifyContent = justify === 0 ? "flex-start" : (justify === 2 ? "flex-end" :
          (justify === 3 ? "space-between" : "center"));
        if (text && el.childElementCount === 0) {
          if (el.textContent !== text) el.textContent = text;
        }
      } else if (kind === K_INPUT) {
        el.type = isPassword ? "password" : "text";
        el.disabled = disabled;
        el.placeholder = placeholder;
        if (el.value !== value) el.value = value;
      } else if (kind === K_TEXTAREA) {
        el.disabled = disabled;
        el.placeholder = placeholder;
        if (el.value !== value) el.value = value;
      } else if (kind === K_IMAGE) {
        if (src && el.getAttribute("src") !== src) el.src = src;
      } else if (kind === K_CANVAS) {
        if (canvasCmds) paintCanvas(el, w, h, canvasCmds);
      } else if (kind === K_WEBVIEW) {
        if (html) {
          if (rec.htmlKey !== html) {
            rec.htmlKey = html;
            rec.urlKey = null;
            el.srcdoc = injectWebViewBridge(html, lo, hi);
          }
        } else if (url && rec.urlKey !== url) {
          rec.urlKey = url;
          rec.htmlKey = null;
          el.removeAttribute("srcdoc");
          el.src = url;
        }
      }
    }

    // Prune unmounted DOM nodes
    for (const [k, rec] of nodes) {
      if (rec.seenGen !== frameGen) {
        if (rec.el.parentNode) rec.el.parentNode.removeChild(rec.el);
        nodes.delete(k);
      }
    }
  }

  function scheduleFrame() {
    if (rafId) return;
    rafId = requestAnimationFrame((ts) => {
      rafId = 0;
      const dt = lastTs ? Math.min(50, Math.max(1, ts - lastTs)) : 16;
      lastTs = ts;
      if (wasm && wasm.grace_web_frame(dt)) {
        scheduleFrame();
      }
    });
  }

  function attachBrowserEvents() {
    let capturedPointer = false;

    window.addEventListener("resize", () => {
      if (wasm) wasm.grace_web_resize(window.innerWidth, window.innerHeight, window.devicePixelRatio || 1);
    });

    rootHost.addEventListener("pointermove", (e) => {
      if (!wasm) return;
      const rect = rootHost.getBoundingClientRect();
      wasm.grace_web_pointer(0, e.clientX - rect.left, e.clientY - rect.top);
    });

    rootHost.addEventListener("pointerdown", (e) => {
      if (!wasm || e.button !== 0) return;
      if (e.target && (e.target.dataset.graceNativeInput || e.target.dataset.graceNativeWebview)) return;
      const rect = rootHost.getBoundingClientRect();
      try { rootHost.setPointerCapture(e.pointerId); capturedPointer = true; } catch (_) {}
      wasm.grace_web_pointer(1, e.clientX - rect.left, e.clientY - rect.top);
    });

    rootHost.addEventListener("pointerup", (e) => {
      if (!wasm || e.button !== 0) return;
      if (capturedPointer) {
        try { rootHost.releasePointerCapture(e.pointerId); } catch (_) {}
        capturedPointer = false;
      }
      if (e.target && (e.target.dataset.graceNativeInput || e.target.dataset.graceNativeWebview)) return;
      const rect = rootHost.getBoundingClientRect();
      wasm.grace_web_pointer(2, e.clientX - rect.left, e.clientY - rect.top);
    });

    const handleKey = (e, isDown) => {
      if (!wasm) return;
      const inInput = document.activeElement && document.activeElement.dataset && document.activeElement.dataset.graceNativeInput;
      const mods = (e.shiftKey ? 1 : 0) | (e.ctrlKey ? 2 : 0) | (e.altKey ? 4 : 0) | (e.metaKey ? 8 : 0);
      if (inInput && !e.ctrlKey && !e.metaKey && e.key !== "Escape") return;
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === "d") e.preventDefault();
      const k = e.key.length === 1 ? e.key.toLowerCase() : e.key;
      const txt = e.key.length === 1 ? e.key : "";
      passStr(k, (kp, kl) => passStr(txt, (tp, tl) => wasm.grace_web_key(kp, kl, tp, tl, mods, isDown ? 1 : 0)));
    };
    window.addEventListener("keydown", (e) => handleKey(e, true));
    window.addEventListener("keyup", (e) => handleKey(e, false));

    window.addEventListener("message", (e) => {
      if (!wasm || !e.data || !e.data.__grace_wv) return;
      const parts = String(e.data.__grace_wv).split(":");
      if (parts.length !== 2) return;
      const hi = parseInt(parts[0], 10) >>> 0;
      const lo = parseInt(parts[1], 10) >>> 0;
      passStr(String(e.data.msg ?? ""), (p, n) => wasm.grace_web_webview_msg(lo, hi, p, n));
    });

    const mq = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)");
    if (mq && mq.addEventListener) {
      mq.addEventListener("change", (e) => {
        if (wasm) wasm.grace_web_theme_changed(e.matches ? 1 : 0);
      });
    }
  }

  function makeImports() {
    const wasiBase = {
      fd_write(fd, iovsPtr, iovsLen, nwrittenPtr) {
        const dv = new DataView(mem.buffer);
        let written = 0;
        let out = "";
        for (let i = 0; i < iovsLen; i++) {
          const ptr = dv.getUint32(iovsPtr + i * 8, true);
          const len = dv.getUint32(iovsPtr + i * 8 + 4, true);
          out += readStr(ptr, len);
          written += len;
        }
        if (out) {
          if (fd === 2) console.error(out.replace(/\n$/, ""));
          else console.log(out.replace(/\n$/, ""));
        }
        dv.setUint32(nwrittenPtr, written, true);
        return 0;
      },
      fd_close() { return 0; },
      fd_seek() { return 0; },
      fd_read() { return 0; },
      fd_prestat_get() { return 8; }, // __WASI_ERRNO_BADF -> ends preopen scan immediately
      fd_prestat_dir_name() { return 8; },
      fd_fdstat_get(fd, bufPtr) {
        if (fd > 2) return 8;
        const dv = new DataView(mem.buffer);
        dv.setUint8(bufPtr, 2); // character device
        dv.setUint16(bufPtr + 2, 0, true);
        dv.setBigUint64(bufPtr + 8, 0n, true);
        dv.setBigUint64(bufPtr + 16, 0n, true);
        return 0;
      },
      clock_time_get(_id, _prec, outPtr) {
        const dv = new DataView(mem.buffer);
        dv.setBigUint64(outPtr, BigInt(Math.round(Date.now())) * 1000000n, true);
        return 0;
      },
      random_get(ptr, len) {
        crypto.getRandomValues(new Uint8Array(mem.buffer, ptr, len));
        return 0;
      },
      environ_sizes_get(cPtr, bPtr) {
        const dv = new DataView(mem.buffer);
        dv.setUint32(cPtr, 0, true); dv.setUint32(bPtr, 0, true); return 0;
      },
      environ_get() { return 0; },
      args_sizes_get(cPtr, bPtr) {
        const dv = new DataView(mem.buffer);
        dv.setUint32(cPtr, 0, true); dv.setUint32(bPtr, 0, true); return 0;
      },
      args_get() { return 0; },
      proc_exit(code) { if (code !== 0) console.error("Grace exited with code", code); }
    };
    const wasi = new Proxy(wasiBase, {
      get(target, prop) {
        if (prop in target) return target[prop];
        return () => 8; // EBADF / ENOSYS safe fallback for unused WASI syscalls
      }
    });

    const grace_web = {
      init(wPtr, hPtr, dprPtr, darkPtr) {
        const dv = new DataView(mem.buffer);
        dv.setInt32(wPtr, window.innerWidth || 1080, true);
        dv.setInt32(hPtr, window.innerHeight || 720, true);
        dv.setFloat64(dprPtr, window.devicePixelRatio || 1, true);
        const dk = window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches ? 1 : 0;
        dv.setInt32(darkPtr, dk, true);
        attachBrowserEvents();
      },
      flush(ptr, len) { flushBinary(ptr, len); },
      request_frame() { scheduleFrame(); },
      set_title(ptr, len) { document.title = readStr(ptr, len); },
      measure_text(ptr, len, fontSize, weight, mono, maxW, outWPtr, outHPtr) {
        const [mw, mh] = measureText(readStr(ptr, len), fontSize, weight, mono, maxW);
        const dv = new DataView(mem.buffer);
        dv.setFloat64(outWPtr, mw, true);
        dv.setFloat64(outHPtr, mh, true);
      },
      is_dark() {
        return (window.matchMedia && window.matchMedia("(prefers-color-scheme: dark)").matches) ? 1 : 0;
      },
      timer_set(id, ms, repeating) {
        const prev = timers.get(id);
        if (prev) {
          if (prev.repeating) clearInterval(prev.handle);
          else clearTimeout(prev.handle);
        }
        const delay = Math.max(1, ms);
        const fn = () => {
          if (!repeating) timers.delete(id);
          if (wasm) wasm.grace_web_timer(id);
        };
        const handle = repeating ? setInterval(fn, delay) : setTimeout(fn, delay);
        timers.set(id, { handle, repeating: !!repeating });
      },
      timer_cancel(id) {
        const prev = timers.get(id);
        if (!prev) return;
        if (prev.repeating) clearInterval(prev.handle);
        else clearTimeout(prev.handle);
        timers.delete(id);
      },
      webview_cmd(lo, hi, cmd, aPtr, aLen, bPtr, bLen) {
        const rec = nodes.get(uidKey(lo, hi));
        if (!rec || rec.kind !== K_WEBVIEW) return;
        const iframe = rec.el;
        const a = readStr(aPtr, aLen);
        void bPtr; void bLen;
        if (cmd === 1) { // LOAD_URL
          rec.urlKey = a; rec.htmlKey = null;
          iframe.removeAttribute("srcdoc");
          iframe.src = a;
        } else if (cmd === 2) { // LOAD_HTML
          rec.htmlKey = a; rec.urlKey = null;
          iframe.srcdoc = injectWebViewBridge(a, lo, hi);
        } else if (cmd === 3) { // EVAL_JS
          try { iframe.contentWindow && iframe.contentWindow.eval(a); } catch (e) { console.warn("WebView eval_js:", e); }
        } else if (cmd === 4) {
          try { iframe.contentWindow && iframe.contentWindow.history.back(); } catch (_) {}
        } else if (cmd === 5) {
          try { iframe.contentWindow && iframe.contentWindow.history.forward(); } catch (_) {}
        } else if (cmd === 6) {
          try { iframe.contentWindow && iframe.contentWindow.location.reload(); } catch (_) {}
        }
      },
      clipboard_set(ptr, len) {
        const txt = readStr(ptr, len);
        if (navigator.clipboard && navigator.clipboard.writeText) {
          navigator.clipboard.writeText(txt).catch(() => {});
        }
      },
      open_url(ptr, len) {
        const u = readStr(ptr, len);
        return window.open(u, "_blank", "noopener,noreferrer") ? 1 : 0;
      }
    };

    return { wasi_snapshot_preview1: wasi, grace_web };
  }

  window.__graceBootWeb = async function (opts) {
    rootHost = document.getElementById("grace-root") || document.body;
    rootHost.style.position = "relative";
    rootHost.style.width = "100vw";
    rootHost.style.height = "100vh";
    rootHost.style.overflow = "hidden";
    rootHost.style.margin = "0";
    rootHost.style.padding = "0";

    const imports = makeImports();
    let inst;
    if (opts.wasmBase64) {
      const bin = atob(opts.wasmBase64);
      const bytes = new Uint8Array(bin.length);
      for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
      inst = (await WebAssembly.instantiate(bytes, imports)).instance;
    } else if (WebAssembly.instantiateStreaming) {
      try {
        inst = (await WebAssembly.instantiateStreaming(fetch(opts.wasmUrl), imports)).instance;
      } catch (_) {
        const resp = await fetch(opts.wasmUrl);
        inst = (await WebAssembly.instantiate(await resp.arrayBuffer(), imports)).instance;
      }
    } else {
      const resp = await fetch(opts.wasmUrl);
      inst = (await WebAssembly.instantiate(await resp.arrayBuffer(), imports)).instance;
    }

    wasm = inst.exports;
    mem = wasm.memory;
    if (wasm._initialize) wasm._initialize();
    wasm.grace_web_start();
    // Expose thin debug hook for automated browser inspection & testing
    window.__graceWeb = { wasm, nodes };
  };
})();
