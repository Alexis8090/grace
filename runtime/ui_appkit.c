/* ==========================================================================
 * runtime/ui_appkit.c — macOS AppKit + QuartzCore + CoreGraphics/CoreText + WKWebView
 *
 * Pure-C Objective-C runtime + `dlopen` backend:
 *   - ZERO `.m` files, ZERO `-framework` linker flags, ARM64 & x86_64 ABI-safe
 *   - Works natively on Apple Silicon / Intel macOS AND cross-compiles from Linux
 *   - Custom flipped layer-backed Retina `GraceRootView` (`NSView` subclass)
 *   - CoreGraphics + CoreText (NSAttributedString) rendering for rounded rects,
 *     gradients, drop shadows, borders, transforms, SF Pro/Menlo typography, Canvas
 *   - Real hosted `NSTextField`, `NSSecureTextField`, `NSScrollView`+`NSTextView`,
 *     and `WKWebView` with `CALayer` rounded clipping & JS<->Grace `postMessage` bridge
 *   - Native `NSMenu` (Cmd+Q/C/V/X/A), `NSPasteboard`, `NSOpenPanel`/`NSSavePanel`,
 *     `NSAppearance` dark/light mode, 60/120Hz `NSRunLoopCommonModes` animations,
 *     and Retina PNG screenshot capture
 * ========================================================================== */

#ifdef __APPLE__

#include <stddef.h>

/* ---------- Pure-C Objective-C & CoreGraphics ABI Types ---------- */

typedef void *NuiId;
typedef void *NuiSel;
typedef void *NuiClass;
typedef signed char NuiBool;
typedef double NuiCGFloat;

typedef struct NuiCGPoint { NuiCGFloat x; NuiCGFloat y; } NuiCGPoint;
typedef struct NuiCGSize  { NuiCGFloat width; NuiCGFloat height; } NuiCGSize;
typedef struct NuiCGRect  { NuiCGPoint origin; NuiCGSize size; } NuiCGRect;
typedef struct NuiNSRange { size_t location; size_t length; } NuiNSRange;

typedef struct NuiMacSyms {
    int loaded;
    int ok;
    int webkit_checked;
    int webkit_ok;

    void *h_objc;
    void *h_found;
    void *h_appkit;
    void *h_qc;
    void *h_cg;
    void *h_wk;

    /* Objective-C runtime */
    NuiClass (*objc_getClass)(const char *);
    NuiSel   (*sel_registerName)(const char *);
    NuiClass (*objc_allocateClassPair)(NuiClass, const char *, size_t);
    void     (*objc_registerClassPair)(NuiClass);
    NuiBool  (*class_addMethod)(NuiClass, NuiSel, void *, const char *);
    NuiBool  (*class_addIvar)(NuiClass, const char *, size_t, uint8_t, const char *);
    void    *(*class_getInstanceVariable)(NuiClass, const char *);
    ptrdiff_t (*ivar_getOffset)(void *);
    void    *(*objc_autoreleasePoolPush)(void);
    void     (*objc_autoreleasePoolPop)(void *);
    void    *objc_msgSend_fn;
    void    *objc_msgSend_stret_fn;
    void    *objc_msgSend_fpret_fn;
    void    *objc_msgSendSuper_fn;
    void    *block_stack_isa;

    /* CoreGraphics */
    void  (*CGContextSaveGState)(void *);
    void  (*CGContextRestoreGState)(void *);
    void  (*CGContextTranslateCTM)(void *, NuiCGFloat, NuiCGFloat);
    void  (*CGContextScaleCTM)(void *, NuiCGFloat, NuiCGFloat);
    void  (*CGContextRotateCTM)(void *, NuiCGFloat);
    void  (*CGContextSetAlpha)(void *, NuiCGFloat);
    void  (*CGContextBeginTransparencyLayer)(void *, void *);
    void  (*CGContextEndTransparencyLayer)(void *);
    void  (*CGContextSetRGBFillColor)(void *, NuiCGFloat, NuiCGFloat, NuiCGFloat, NuiCGFloat);
    void  (*CGContextSetRGBStrokeColor)(void *, NuiCGFloat, NuiCGFloat, NuiCGFloat, NuiCGFloat);
    void  (*CGContextSetLineWidth)(void *, NuiCGFloat);
    void  (*CGContextFillRect)(void *, NuiCGRect);
    void  (*CGContextStrokeRect)(void *, NuiCGRect);
    void  (*CGContextClipToRect)(void *, NuiCGRect);
    void  (*CGContextBeginPath)(void *);
    void  (*CGContextMoveToPoint)(void *, NuiCGFloat, NuiCGFloat);
    void  (*CGContextAddLineToPoint)(void *, NuiCGFloat, NuiCGFloat);
    void  (*CGContextAddArc)(void *, NuiCGFloat, NuiCGFloat, NuiCGFloat, NuiCGFloat, NuiCGFloat, int);
    void  (*CGContextClosePath)(void *);
    void  (*CGContextFillPath)(void *);
    void  (*CGContextStrokePath)(void *);
    void  (*CGContextAddPath)(void *, void *);
    void  (*CGContextClip)(void *);
    void  (*CGContextSetShadowWithColor)(void *, NuiCGSize, NuiCGFloat, void *);
    void *(*CGPathCreateWithRoundedRect)(NuiCGRect, NuiCGFloat, NuiCGFloat, const void *);
    void  (*CGPathRelease)(void *);
    void *(*CGColorSpaceCreateDeviceRGB)(void);
    void  (*CGColorSpaceRelease)(void *);
    void *(*CGColorCreate)(void *, const NuiCGFloat *);
    void  (*CGColorRelease)(void *);
    void *(*CGGradientCreateWithColorComponents)(void *, const NuiCGFloat *, const NuiCGFloat *, size_t);
    void  (*CGGradientRelease)(void *);
    void  (*CGContextDrawLinearGradient)(void *, void *, NuiCGPoint, NuiCGPoint, uint32_t);
    void  (*CGContextSetAllowsAntialiasing)(void *, int);
    void  (*CGContextSetShouldAntialias)(void *, int);
    void  (*CGContextSetAllowsFontSmoothing)(void *, int);
    void  (*CGContextSetShouldSmoothFonts)(void *, int);

    /* AppKit global string keys (loaded via dlsym) */
    NuiId *kNSFontAttributeName;
    NuiId *kNSForegroundColorAttributeName;
    NuiId *kNSParagraphStyleAttributeName;
    NuiId *kNSRunLoopCommonModes;
    NuiId *kNSDefaultRunLoopMode;
    NuiId *kNSPasteboardTypeString;
} NuiMacSyms;

static NuiMacSyms g_mac;
static NuiClass g_mac_root_view_cls = NULL;
static NuiClass g_mac_overlay_view_cls = NULL;
static NuiClass g_mac_win_del_cls = NULL;
static NuiClass g_mac_ctrl_del_cls = NULL;
static NuiClass g_mac_wk_handler_cls = NULL;
static NuiClass g_mac_timer_cls = NULL;
static ptrdiff_t g_mac_iv_win = 0;
static ptrdiff_t g_mac_iv_ov_win = 0;
static ptrdiff_t g_mac_iv_ctrl_win = 0;
static ptrdiff_t g_mac_iv_elem = 0;
static ptrdiff_t g_mac_iv_win_d = 0;
static ptrdiff_t g_mac_iv_wk_win = 0;
static ptrdiff_t g_mac_iv_wk_el = 0;
static ptrdiff_t g_mac_iv_tmr = 0;

/* Cached NSImage table */
typedef struct NuiMacImgEntry { char *path; NuiId img; } NuiMacImgEntry;
static NuiMacImgEntry *g_mac_img_cache = NULL;
static int g_mac_img_len = 0, g_mac_img_cap = 0;

/* ---------- Typed Objective-C Message Send Wrappers (ARM64 + x86_64 ABI Safe) ---------- */

static inline NuiSel MSEL(const char *name) { return g_mac.sel_registerName(name); }
static inline NuiId  MCLS(const char *name) { return (NuiId)g_mac.objc_getClass(name); }

static inline NuiId msg_id(NuiId o, const char *s) {
    return ((NuiId (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline void msg_void(NuiId o, const char *s) {
    ((void (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline NuiId msg_id_id(NuiId o, const char *s, NuiId a) {
    return ((NuiId (*)(NuiId, NuiSel, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), a);
}
static inline NuiId msg_id_id_id(NuiId o, const char *s, NuiId a, NuiId b) {
    return ((NuiId (*)(NuiId, NuiSel, NuiId, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), a, b);
}
static inline void msg_void_id(NuiId o, const char *s, NuiId a) {
    ((void (*)(NuiId, NuiSel, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), a);
}
static inline void msg_void_id_id(NuiId o, const char *s, NuiId a, NuiId b) {
    ((void (*)(NuiId, NuiSel, NuiId, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), a, b);
}
static inline void msg_void_bool(NuiId o, const char *s, NuiBool v) {
    ((void (*)(NuiId, NuiSel, NuiBool))g_mac.objc_msgSend_fn)(o, MSEL(s), v);
}
static inline void msg_void_i64(NuiId o, const char *s, int64_t v) {
    ((void (*)(NuiId, NuiSel, int64_t))g_mac.objc_msgSend_fn)(o, MSEL(s), v);
}
static inline void msg_void_f64(NuiId o, const char *s, NuiCGFloat v) {
    ((void (*)(NuiId, NuiSel, NuiCGFloat))g_mac.objc_msgSend_fn)(o, MSEL(s), v);
}
static inline int64_t msg_i64(NuiId o, const char *s) {
    return ((int64_t (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline NuiBool msg_bool(NuiId o, const char *s) {
    return ((NuiBool (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline NuiBool msg_bool_id(NuiId o, const char *s, NuiId a) {
    return ((NuiBool (*)(NuiId, NuiSel, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), a);
}
static inline const char *msg_cstr(NuiId o, const char *s) {
    return ((const char *(*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline NuiId msg_id_cstr(NuiId o, const char *s, const char *a) {
    return ((NuiId (*)(NuiId, NuiSel, const char *))g_mac.objc_msgSend_fn)(o, MSEL(s), a);
}
static inline NuiId msg_id_rect(NuiId o, const char *s, NuiCGRect r) {
    return ((NuiId (*)(NuiId, NuiSel, NuiCGRect))g_mac.objc_msgSend_fn)(o, MSEL(s), r);
}
static inline void msg_void_rect(NuiId o, const char *s, NuiCGRect r) {
    ((void (*)(NuiId, NuiSel, NuiCGRect))g_mac.objc_msgSend_fn)(o, MSEL(s), r);
}
static inline void msg_void_size(NuiId o, const char *s, NuiCGSize sz) {
    ((void (*)(NuiId, NuiSel, NuiCGSize))g_mac.objc_msgSend_fn)(o, MSEL(s), sz);
}
static inline NuiCGPoint msg_point(NuiId o, const char *s) {
    return ((NuiCGPoint (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
}
static inline NuiCGPoint msg_point_pt_id(NuiId o, const char *s, NuiCGPoint pt, NuiId v) {
    return ((NuiCGPoint (*)(NuiId, NuiSel, NuiCGPoint, NuiId))g_mac.objc_msgSend_fn)(o, MSEL(s), pt, v);
}
static inline NuiCGFloat msg_f64(NuiId o, const char *s) {
#if defined(__x86_64__)
    return ((NuiCGFloat (*)(NuiId, NuiSel))g_mac.objc_msgSend_fpret_fn)(o, MSEL(s));
#else
    return ((NuiCGFloat (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
#endif
}
static inline NuiCGRect msg_rect(NuiId o, const char *s) {
#if defined(__x86_64__)
    NuiCGRect out;
    ((void (*)(NuiCGRect *, NuiId, NuiSel))g_mac.objc_msgSend_stret_fn)(&out, o, MSEL(s));
    return out;
#else
    return ((NuiCGRect (*)(NuiId, NuiSel))g_mac.objc_msgSend_fn)(o, MSEL(s));
#endif
}

static inline NuiId nui_nsstr(const char *s) {
    return msg_id_cstr(MCLS("NSString"), "stringWithUTF8String:", s ? s : "");
}

static inline NuiId nui_nscolor(float r, float g, float b, float a) {
    return ((NuiId (*)(NuiId, NuiSel, NuiCGFloat, NuiCGFloat, NuiCGFloat, NuiCGFloat))g_mac.objc_msgSend_fn)(
        MCLS("NSColor"), MSEL("colorWithSRGBRed:green:blue:alpha:"), (NuiCGFloat)r, (NuiCGFloat)g, (NuiCGFloat)b, (NuiCGFloat)a
    );
}

static inline NuiId nui_nsfont(double size, int weight, int mono) {
    /* Map CSS font weight (100..900) to NSFontWeight (-1.0..1.0) */
    NuiCGFloat fw = 0.0;
    if (weight >= 700) fw = 0.4;       /* NSFontWeightBold */
    else if (weight >= 600) fw = 0.3;  /* NSFontWeightSemibold */
    else if (weight >= 500) fw = 0.23; /* NSFontWeightMedium */
    else if (weight <= 300) fw = -0.4; /* NSFontWeightLight */
    if (mono) {
        return ((NuiId (*)(NuiId, NuiSel, NuiCGFloat, NuiCGFloat))g_mac.objc_msgSend_fn)(
            MCLS("NSFont"), MSEL("monospacedSystemFontOfSize:weight:"), (NuiCGFloat)size, fw
        );
    }
    return ((NuiId (*)(NuiId, NuiSel, NuiCGFloat, NuiCGFloat))g_mac.objc_msgSend_fn)(
        MCLS("NSFont"), MSEL("systemFontOfSize:weight:"), (NuiCGFloat)size, fw
    );
}

#define NUI_MAC_SYM(h, field, sym) do { *(void **)(&g_mac.field) = dlsym((h), (sym)); } while (0)

static int nui_mac_load_libs(void) {
    if (g_mac.loaded) return g_mac.ok;
    g_mac.loaded = 1;
    g_mac.h_objc   = dlopen("/usr/lib/libobjc.A.dylib", RTLD_LAZY | RTLD_GLOBAL);
    g_mac.h_found  = dlopen("/System/Library/Frameworks/Foundation.framework/Foundation", RTLD_LAZY | RTLD_GLOBAL);
    g_mac.h_appkit = dlopen("/System/Library/Frameworks/AppKit.framework/AppKit", RTLD_LAZY | RTLD_GLOBAL);
    g_mac.h_qc     = dlopen("/System/Library/Frameworks/QuartzCore.framework/QuartzCore", RTLD_LAZY | RTLD_GLOBAL);
    g_mac.h_cg     = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_mac.h_objc || !g_mac.h_appkit || !g_mac.h_cg) return 0;

    NUI_MAC_SYM(g_mac.h_objc, objc_getClass, "objc_getClass");
    NUI_MAC_SYM(g_mac.h_objc, sel_registerName, "sel_registerName");
    NUI_MAC_SYM(g_mac.h_objc, objc_allocateClassPair, "objc_allocateClassPair");
    NUI_MAC_SYM(g_mac.h_objc, objc_registerClassPair, "objc_registerClassPair");
    NUI_MAC_SYM(g_mac.h_objc, class_addMethod, "class_addMethod");
    NUI_MAC_SYM(g_mac.h_objc, class_addIvar, "class_addIvar");
    NUI_MAC_SYM(g_mac.h_objc, class_getInstanceVariable, "class_getInstanceVariable");
    NUI_MAC_SYM(g_mac.h_objc, ivar_getOffset, "ivar_getOffset");
    NUI_MAC_SYM(g_mac.h_objc, objc_autoreleasePoolPush, "objc_autoreleasePoolPush");
    NUI_MAC_SYM(g_mac.h_objc, objc_autoreleasePoolPop, "objc_autoreleasePoolPop");
    g_mac.objc_msgSend_fn       = dlsym(g_mac.h_objc, "objc_msgSend");
    g_mac.objc_msgSend_stret_fn = dlsym(g_mac.h_objc, "objc_msgSend_stret");
    g_mac.objc_msgSend_fpret_fn = dlsym(g_mac.h_objc, "objc_msgSend_fpret");
    g_mac.objc_msgSendSuper_fn  = dlsym(g_mac.h_objc, "objc_msgSendSuper");
    g_mac.block_stack_isa       = dlsym(RTLD_DEFAULT, "_NSConcreteStackBlock");

    NUI_MAC_SYM(g_mac.h_cg, CGContextSaveGState, "CGContextSaveGState");
    NUI_MAC_SYM(g_mac.h_cg, CGContextRestoreGState, "CGContextRestoreGState");
    NUI_MAC_SYM(g_mac.h_cg, CGContextTranslateCTM, "CGContextTranslateCTM");
    NUI_MAC_SYM(g_mac.h_cg, CGContextScaleCTM, "CGContextScaleCTM");
    NUI_MAC_SYM(g_mac.h_cg, CGContextRotateCTM, "CGContextRotateCTM");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetAlpha, "CGContextSetAlpha");
    NUI_MAC_SYM(g_mac.h_cg, CGContextBeginTransparencyLayer, "CGContextBeginTransparencyLayer");
    NUI_MAC_SYM(g_mac.h_cg, CGContextEndTransparencyLayer, "CGContextEndTransparencyLayer");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetRGBFillColor, "CGContextSetRGBFillColor");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetRGBStrokeColor, "CGContextSetRGBStrokeColor");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetLineWidth, "CGContextSetLineWidth");
    NUI_MAC_SYM(g_mac.h_cg, CGContextFillRect, "CGContextFillRect");
    NUI_MAC_SYM(g_mac.h_cg, CGContextStrokeRect, "CGContextStrokeRect");
    NUI_MAC_SYM(g_mac.h_cg, CGContextClipToRect, "CGContextClipToRect");
    NUI_MAC_SYM(g_mac.h_cg, CGContextBeginPath, "CGContextBeginPath");
    NUI_MAC_SYM(g_mac.h_cg, CGContextMoveToPoint, "CGContextMoveToPoint");
    NUI_MAC_SYM(g_mac.h_cg, CGContextAddLineToPoint, "CGContextAddLineToPoint");
    NUI_MAC_SYM(g_mac.h_cg, CGContextAddArc, "CGContextAddArc");
    NUI_MAC_SYM(g_mac.h_cg, CGContextClosePath, "CGContextClosePath");
    NUI_MAC_SYM(g_mac.h_cg, CGContextFillPath, "CGContextFillPath");
    NUI_MAC_SYM(g_mac.h_cg, CGContextStrokePath, "CGContextStrokePath");
    NUI_MAC_SYM(g_mac.h_cg, CGContextAddPath, "CGContextAddPath");
    NUI_MAC_SYM(g_mac.h_cg, CGContextClip, "CGContextClip");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetShadowWithColor, "CGContextSetShadowWithColor");
    NUI_MAC_SYM(g_mac.h_cg, CGPathCreateWithRoundedRect, "CGPathCreateWithRoundedRect");
    NUI_MAC_SYM(g_mac.h_cg, CGPathRelease, "CGPathRelease");
    NUI_MAC_SYM(g_mac.h_cg, CGColorSpaceCreateDeviceRGB, "CGColorSpaceCreateDeviceRGB");
    NUI_MAC_SYM(g_mac.h_cg, CGColorSpaceRelease, "CGColorSpaceRelease");
    NUI_MAC_SYM(g_mac.h_cg, CGColorCreate, "CGColorCreate");
    NUI_MAC_SYM(g_mac.h_cg, CGColorRelease, "CGColorRelease");
    NUI_MAC_SYM(g_mac.h_cg, CGGradientCreateWithColorComponents, "CGGradientCreateWithColorComponents");
    NUI_MAC_SYM(g_mac.h_cg, CGGradientRelease, "CGGradientRelease");
    NUI_MAC_SYM(g_mac.h_cg, CGContextDrawLinearGradient, "CGContextDrawLinearGradient");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetAllowsAntialiasing, "CGContextSetAllowsAntialiasing");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetShouldAntialias, "CGContextSetShouldAntialias");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetAllowsFontSmoothing, "CGContextSetAllowsFontSmoothing");
    NUI_MAC_SYM(g_mac.h_cg, CGContextSetShouldSmoothFonts, "CGContextSetShouldSmoothFonts");

    g_mac.kNSFontAttributeName            = (NuiId *)dlsym(g_mac.h_appkit, "NSFontAttributeName");
    g_mac.kNSForegroundColorAttributeName = (NuiId *)dlsym(g_mac.h_appkit, "NSForegroundColorAttributeName");
    g_mac.kNSParagraphStyleAttributeName  = (NuiId *)dlsym(g_mac.h_appkit, "NSParagraphStyleAttributeName");
    g_mac.kNSRunLoopCommonModes           = (NuiId *)dlsym(g_mac.h_found, "NSRunLoopCommonModes");
    g_mac.kNSDefaultRunLoopMode           = (NuiId *)dlsym(g_mac.h_found, "NSDefaultRunLoopMode");
    g_mac.kNSPasteboardTypeString         = (NuiId *)dlsym(g_mac.h_appkit, "NSPasteboardTypeString");

    g_mac.ok = (g_mac.objc_getClass && g_mac.sel_registerName && g_mac.objc_msgSend_fn &&
                g_mac.CGContextFillRect && g_mac.CGPathCreateWithRoundedRect) ? 1 : 0;
    return g_mac.ok;
}

static int nui_mac_load_webkit(void) {
    if (g_mac.webkit_checked) return g_mac.webkit_ok;
    g_mac.webkit_checked = 1;
    g_mac.h_wk = dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_LAZY | RTLD_GLOBAL);
    g_mac.webkit_ok = (g_mac.h_wk && g_mac.objc_getClass && g_mac.objc_getClass("WKWebView")) ? 1 : 0;
    return g_mac.webkit_ok;
}

/* ---------- CoreGraphics / CoreText Helpers ---------- */

static void nui_cg_add_rrect(void *cg, double x, double y, double w, double h, double r) {
    if (w <= 0.0 || h <= 0.0) return;
    double mr = nui_fmind(w, h) * 0.499;
    if (r < 0.0) r = 0.0;
    if (r > mr) r = mr;
    NuiCGRect rc = { { x, y }, { w, h } };
    void *path = g_mac.CGPathCreateWithRoundedRect(rc, r, r, NULL);
    g_mac.CGContextAddPath(cg, path);
    g_mac.CGPathRelease(path);
}

static NuiId nui_mac_make_attr_str(const char *text, double font_size, int weight, int mono, NuiColor color, int align, int truncate) {
    NuiId ns_txt = nui_nsstr(text ? text : "");
    NuiId font = nui_nsfont(font_size, weight, mono);
    NuiId col = nui_nscolor(color.r, color.g, color.b, color.a);
    NuiId pstyle = msg_id(msg_id(MCLS("NSMutableParagraphStyle"), "alloc"), "init");
    /* NSTextAlignment: Left=0, Right=1, Center=2 (macOS AppKit) */
    int64_t ns_align = (align == NUI_TEXT_CENTER) ? 2 : (align == NUI_TEXT_RIGHT ? 1 : 0);
    msg_void_i64(pstyle, "setAlignment:", ns_align);
    if (truncate) msg_void_i64(pstyle, "setLineBreakMode:", 4); /* NSLineBreakByTruncatingTail */
    else msg_void_i64(pstyle, "setLineBreakMode:", 0);          /* NSLineBreakByWordWrapping */

    NuiId dict = msg_id(MCLS("NSMutableDictionary"), "dictionary");
    if (g_mac.kNSFontAttributeName && *g_mac.kNSFontAttributeName && font) {
        msg_void_id_id(dict, "setObject:forKey:", font, *g_mac.kNSFontAttributeName);
    }
    if (g_mac.kNSForegroundColorAttributeName && *g_mac.kNSForegroundColorAttributeName && col) {
        msg_void_id_id(dict, "setObject:forKey:", col, *g_mac.kNSForegroundColorAttributeName);
    }
    if (g_mac.kNSParagraphStyleAttributeName && *g_mac.kNSParagraphStyleAttributeName && pstyle) {
        msg_void_id_id(dict, "setObject:forKey:", pstyle, *g_mac.kNSParagraphStyleAttributeName);
    }
    NuiId astr = msg_id_id_id(msg_id(MCLS("NSAttributedString"), "alloc"), "initWithString:attributes:", ns_txt, dict);
    msg_void(pstyle, "release");
    return astr;
}

static NuiId nui_mac_get_image(const char *path) {
    if (!path || !path[0]) return NULL;
    for (int i = 0; i < g_mac_img_len; i++) {
        if (strcmp(g_mac_img_cache[i].path, path) == 0) return g_mac_img_cache[i].img;
    }
    NuiId img = msg_id_id(msg_id(MCLS("NSImage"), "alloc"), "initWithContentsOfFile:", nui_nsstr(path));
    if (!img) return NULL;
    if (g_mac_img_len >= g_mac_img_cap) {
        g_mac_img_cap = g_mac_img_cap ? g_mac_img_cap * 2 : 16;
        g_mac_img_cache = (NuiMacImgEntry *)realloc(g_mac_img_cache, (size_t)g_mac_img_cap * sizeof(NuiMacImgEntry));
    }
    g_mac_img_cache[g_mac_img_len].path = nui_strdup(path);
    g_mac_img_cache[g_mac_img_len].img = img;
    g_mac_img_len++;
    return img;
}

/* ---------- Canvas Execution on CoreGraphics ---------- */

static void nui_mac_paint_canvas(NuiElem *el, void *cg) {
    if (!el || !cg || el->w <= 0.5 || el->h <= 0.5) return;
    nui_record_canvas(el);
    const double pi2 = 6.28318530717958647692;
    void *cs = g_mac.CGColorSpaceCreateDeviceRGB();

    for (int i = 0; i < el->canvas.cmd_len; i++) {
        const NuiCanvasCmd *c = &el->canvas.cmds[i];
        switch (c->op) {
            case NUI_COP_CLEAR:
                g_mac.CGContextSetRGBFillColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextFillRect(cg, (NuiCGRect){ { 0, 0 }, { el->w, el->h } });
                break;
            case NUI_COP_FILL_RECT:
                g_mac.CGContextSetRGBFillColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextFillRect(cg, (NuiCGRect){ { c->a, c->b }, { c->c, c->d } });
                break;
            case NUI_COP_STROKE_RECT:
                g_mac.CGContextSetRGBStrokeColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextSetLineWidth(cg, c->e > 0.0 ? c->e : 1.0);
                g_mac.CGContextStrokeRect(cg, (NuiCGRect){ { c->a, c->b }, { c->c, c->d } });
                break;
            case NUI_COP_FILL_RRECT:
                g_mac.CGContextSetRGBFillColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextBeginPath(cg);
                nui_cg_add_rrect(cg, c->a, c->b, c->c, c->d, c->e);
                g_mac.CGContextFillPath(cg);
                break;
            case NUI_COP_STROKE_RRECT:
                g_mac.CGContextSetRGBStrokeColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextSetLineWidth(cg, c->f > 0.0 ? c->f : 1.0);
                g_mac.CGContextBeginPath(cg);
                nui_cg_add_rrect(cg, c->a, c->b, c->c, c->d, c->e);
                g_mac.CGContextStrokePath(cg);
                break;
            case NUI_COP_FILL_CIRCLE:
                g_mac.CGContextSetRGBFillColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextBeginPath(cg);
                g_mac.CGContextAddArc(cg, c->a, c->b, c->c, 0.0, pi2, 0);
                g_mac.CGContextFillPath(cg);
                break;
            case NUI_COP_STROKE_CIRCLE:
                g_mac.CGContextSetRGBStrokeColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextSetLineWidth(cg, c->d > 0.0 ? c->d : 1.0);
                g_mac.CGContextBeginPath(cg);
                g_mac.CGContextAddArc(cg, c->a, c->b, c->c, 0.0, pi2, 0);
                g_mac.CGContextStrokePath(cg);
                break;
            case NUI_COP_LINE:
                g_mac.CGContextSetRGBStrokeColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextSetLineWidth(cg, c->e > 0.0 ? c->e : 1.0);
                g_mac.CGContextBeginPath(cg);
                g_mac.CGContextMoveToPoint(cg, c->a, c->b);
                g_mac.CGContextAddLineToPoint(cg, c->c, c->d);
                g_mac.CGContextStrokePath(cg);
                break;
            case NUI_COP_FILL_GRAD_RECT: {
                g_mac.CGContextSaveGState(cg);
                g_mac.CGContextBeginPath(cg);
                nui_cg_add_rrect(cg, c->a, c->b, c->c, c->d, c->e);
                g_mac.CGContextClip(cg);
                NuiCGFloat comps[8] = { c->col1.r, c->col1.g, c->col1.b, c->col1.a,
                                        c->col2.r, c->col2.g, c->col2.b, c->col2.a };
                NuiCGFloat locs[2] = { 0.0, 1.0 };
                void *grad = g_mac.CGGradientCreateWithColorComponents(cs, comps, locs, 2);
                double rad = (c->f - 90.0) * 3.14159265358979323846 / 180.0;
                double cx = c->a + c->c * 0.5, cy = c->b + c->d * 0.5;
                double dx = cos(rad) * c->c * 0.5, dy = sin(rad) * c->d * 0.5;
                g_mac.CGContextDrawLinearGradient(cg, grad, (NuiCGPoint){ cx - dx, cy - dy }, (NuiCGPoint){ cx + dx, cy + dy }, 3);
                g_mac.CGGradientRelease(grad);
                g_mac.CGContextRestoreGState(cg);
                break;
            }
            case NUI_COP_FILL_TEXT:
                if (c->text && c->text[0]) {
                    NuiId astr = nui_mac_make_attr_str(c->text, c->c > 0.0 ? c->c : 13.0, 500, 0, c->col1, NUI_TEXT_LEFT, 0);
                    NuiCGRect tr = { { c->a, c->b }, { nui_fmaxd(20.0, el->w - c->a), 64.0 } };
                    msg_void_rect(astr, "drawInRect:", tr);
                    msg_void(astr, "release");
                }
                break;
            case NUI_COP_BEGIN_PATH: g_mac.CGContextBeginPath(cg); break;
            case NUI_COP_MOVE_TO:    g_mac.CGContextMoveToPoint(cg, c->a, c->b); break;
            case NUI_COP_LINE_TO:    g_mac.CGContextAddLineToPoint(cg, c->a, c->b); break;
            case NUI_COP_CLOSE_PATH: g_mac.CGContextClosePath(cg); break;
            case NUI_COP_FILL_PATH:
                g_mac.CGContextSetRGBFillColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextFillPath(cg);
                break;
            case NUI_COP_STROKE_PATH:
                g_mac.CGContextSetRGBStrokeColor(cg, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_mac.CGContextSetLineWidth(cg, c->a > 0.0 ? c->a : 1.0);
                g_mac.CGContextStrokePath(cg);
                break;
            case NUI_COP_SAVE:      g_mac.CGContextSaveGState(cg); break;
            case NUI_COP_RESTORE:   g_mac.CGContextRestoreGState(cg); break;
            case NUI_COP_TRANSLATE: g_mac.CGContextTranslateCTM(cg, c->a, c->b); break;
            case NUI_COP_SCALE:     g_mac.CGContextScaleCTM(cg, c->a, c->b); break;
            case NUI_COP_ROTATE:    g_mac.CGContextRotateCTM(cg, c->a); break;
        }
    }
    g_mac.CGColorSpaceRelease(cs);
}

/* ---------- CoreGraphics / CoreText Tree Painting ---------- */

/* overlay_pass: 0 = base pass (skip z_index > 0), 1 = search for z_index > 0 roots, 2 = paint inside overlay subtree */
static void nui_mac_paint_elem(NuiWindow *win, NuiElem *el, void *cg, void *cs, int overlay_pass) {
    if (!el || el->style.display == NUI_DISPLAY_NONE) return;
    if (el->w <= 0.0 && el->h <= 0.0 && el->child_len == 0) return;

    /* Base pass skips z_index > 0 elements so they float cleanly ABOVE WKWebView/NSTextField! */
    if (overlay_pass == 0 && el->style.z_index > 0) return;
    if (overlay_pass == 1 && el->style.z_index <= 0) {
        /* Walk children in case an overlay lives inside a container */
        g_mac.CGContextSaveGState(cg);
        g_mac.CGContextTranslateCTM(cg, el->x - el->scroll_x, el->y - el->scroll_y);
        for (int i = 0; i < el->child_len; i++) {
            nui_mac_paint_elem(win, el->children[i], cg, cs, 1);
        }
        g_mac.CGContextRestoreGState(cg);
        return;
    }
    int child_pass = (overlay_pass >= 1) ? 2 : 0;

    const NuiStyle *st = &el->style;
    double opacity = el->a_opacity.inited ? el->a_opacity.cur : st->opacity;
    if (opacity <= 0.001) return;

    double scale = el->a_scale.inited ? el->a_scale.cur : st->scale;
    double tx = el->a_tx.inited ? el->a_tx.cur : st->translate_x;
    double ty = el->a_ty.inited ? el->a_ty.cur : st->translate_y;
    double rot = el->a_rot.inited ? el->a_rot.cur : st->rotate_deg;
    double radius = st->radius_full ? (nui_fmind(el->w, el->h) * 0.5)
                                    : (el->a_radius.inited ? el->a_radius.cur : st->radius);

    g_mac.CGContextSaveGState(cg);
    g_mac.CGContextTranslateCTM(cg, el->x + tx, el->y + ty);

    if (nui_fabsd(scale - 1.0) > 1e-4 || nui_fabsd(rot) > 1e-4) {
        g_mac.CGContextTranslateCTM(cg, el->w * 0.5, el->h * 0.5);
        if (nui_fabsd(rot) > 1e-4) g_mac.CGContextRotateCTM(cg, rot * 3.14159265358979323846 / 180.0);
        if (nui_fabsd(scale - 1.0) > 1e-4) g_mac.CGContextScaleCTM(cg, scale, scale);
        g_mac.CGContextTranslateCTM(cg, -el->w * 0.5, -el->h * 0.5);
    }

    int pushed_layer = 0;
    if (opacity < 0.999) {
        g_mac.CGContextSetAlpha(cg, opacity);
        g_mac.CGContextBeginTransparencyLayer(cg, NULL);
        pushed_layer = 1;
    }

    NuiColor bg = {
        (float)(el->a_bg_r.inited ? el->a_bg_r.cur : st->bg.r),
        (float)(el->a_bg_g.inited ? el->a_bg_g.cur : st->bg.g),
        (float)(el->a_bg_b.inited ? el->a_bg_b.cur : st->bg.b),
        (float)(el->a_bg_a.inited ? el->a_bg_a.cur : (st->bg.set ? st->bg.a : 0.0f)),
        1
    };
    NuiColor fg = {
        (float)(el->a_fg_r.inited ? el->a_fg_r.cur : st->color.r),
        (float)(el->a_fg_g.inited ? el->a_fg_g.cur : st->color.g),
        (float)(el->a_fg_b.inited ? el->a_fg_b.cur : st->color.b),
        (float)(el->a_fg_a.inited ? el->a_fg_a.cur : st->color.a),
        1
    };
    int is_dark = nui_win_effective_dark(win);

    /* 1. Outset shadow + Background / Linear Gradient */
    if (el->w > 0.5 && el->h > 0.5 && (st->has_shadow || st->has_grad || bg.a > 0.002f)) {
        if (st->has_shadow) {
            g_mac.CGContextSaveGState(cg);
            NuiCGFloat sc[4] = { st->shadow_color.r, st->shadow_color.g, st->shadow_color.b, st->shadow_color.a };
            void *cg_sc = g_mac.CGColorCreate(cs, sc);
            g_mac.CGContextSetShadowWithColor(cg, (NuiCGSize){ st->shadow_x, -st->shadow_y }, st->shadow_blur, cg_sc);
            g_mac.CGColorRelease(cg_sc);
            g_mac.CGContextSetRGBFillColor(cg, bg.a > 0.01f ? bg.r : 0.0, bg.a > 0.01f ? bg.g : 0.0,
                                           bg.a > 0.01f ? bg.b : 0.0, bg.a > 0.01f ? bg.a : 1.0);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextFillPath(cg);
            g_mac.CGContextRestoreGState(cg);
        }
        if (st->has_grad && st->grad_from.set && st->grad_to.set) {
            g_mac.CGContextSaveGState(cg);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextClip(cg);
            NuiCGFloat comps[8] = { st->grad_from.r, st->grad_from.g, st->grad_from.b, st->grad_from.a,
                                    st->grad_to.r, st->grad_to.g, st->grad_to.b, st->grad_to.a };
            NuiCGFloat locs[2] = { 0.0, 1.0 };
            void *grad = g_mac.CGGradientCreateWithColorComponents(cs, comps, locs, 2);
            double rad = (st->grad_angle - 90.0) * 3.14159265358979323846 / 180.0;
            double cx = el->w * 0.5, cy = el->h * 0.5;
            double dx = cos(rad) * el->w * 0.5, dy = sin(rad) * el->h * 0.5;
            g_mac.CGContextDrawLinearGradient(cg, grad, (NuiCGPoint){ cx - dx, cy - dy }, (NuiCGPoint){ cx + dx, cy + dy }, 3);
            g_mac.CGGradientRelease(grad);
            g_mac.CGContextRestoreGState(cg);
        } else if (bg.a > 0.002f && !st->has_shadow) {
            g_mac.CGContextSetRGBFillColor(cg, bg.r, bg.g, bg.b, bg.a);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextFillPath(cg);
        }
    }

    /* 2. Specialized controls & content */
    if (el->kind == NUI_KIND_SWITCH) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : (el->checked ? 1.0 : 0.0);
        NuiColor off_c = is_dark ? nui_hex_u32(0x3f3f46, 1.0f) : nui_hex_u32(0xd4d4d8, 1.0f);
        NuiColor on_c  = nui_hex_u32(0x6366f1, 1.0f);
        g_mac.CGContextSetRGBFillColor(cg, off_c.r + (on_c.r - off_c.r) * t,
                                       off_c.g + (on_c.g - off_c.g) * t,
                                       off_c.b + (on_c.b - off_c.b) * t, 1.0);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, 0, 0, el->w, el->h, el->h * 0.5);
        g_mac.CGContextFillPath(cg);
        double kd = nui_fmaxd(8.0, el->h - 6.0);
        double kx = 3.0 + (el->w - kd - 6.0) * t;
        g_mac.CGContextSetRGBFillColor(cg, 1.0, 1.0, 1.0, 1.0);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, kx, 3.0, kd, kd, kd * 0.5);
        g_mac.CGContextFillPath(cg);
    } else if (el->kind == NUI_KIND_CHECKBOX) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : (el->checked ? 1.0 : 0.0);
        if (t > 0.01) {
            g_mac.CGContextSetRGBFillColor(cg, 0.388, 0.400, 0.945, t);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextFillPath(cg);
            g_mac.CGContextSetRGBStrokeColor(cg, 1.0, 1.0, 1.0, t);
            g_mac.CGContextSetLineWidth(cg, 2.2);
            g_mac.CGContextBeginPath(cg);
            g_mac.CGContextMoveToPoint(cg, el->w * 0.24, el->h * 0.52);
            g_mac.CGContextAddLineToPoint(cg, el->w * 0.44, el->h * 0.72);
            g_mac.CGContextAddLineToPoint(cg, el->w * 0.78, el->h * 0.30);
            g_mac.CGContextStrokePath(cg);
        } else {
            g_mac.CGContextSetRGBStrokeColor(cg, 0.45, 0.45, 0.50, 1.0);
            g_mac.CGContextSetLineWidth(cg, 1.5);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0.75, 0.75, el->w - 1.5, el->h - 1.5, radius);
            g_mac.CGContextStrokePath(cg);
        }
    } else if (el->kind == NUI_KIND_SLIDER) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : 0.0;
        double pad = 8.0, tw = nui_fmaxd(1.0, el->w - pad * 2.0), cy = el->h * 0.5;
        g_mac.CGContextSetRGBFillColor(cg, is_dark ? 0.24 : 0.85, is_dark ? 0.24 : 0.85, is_dark ? 0.28 : 0.88, 1.0);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, pad, cy - 3.0, tw, 6.0, 3.0);
        g_mac.CGContextFillPath(cg);
        NuiColor ac = st->color.set ? fg : nui_hex_u32(0x6366f1, 1.0f);
        g_mac.CGContextSetRGBFillColor(cg, ac.r, ac.g, ac.b, ac.a);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, pad, cy - 3.0, nui_fmaxd(6.0, tw * t), 6.0, 3.0);
        g_mac.CGContextFillPath(cg);
        double kx = pad + tw * t - 8.0;
        g_mac.CGContextSaveGState(cg);
        NuiCGFloat ksc[4] = { 0.0, 0.0, 0.0, is_dark ? 0.45 : 0.22 };
        void *cg_ksc = g_mac.CGColorCreate(cs, ksc);
        g_mac.CGContextSetShadowWithColor(cg, (NuiCGSize){ 0.0, -1.0 }, 3.0, cg_ksc);
        g_mac.CGColorRelease(cg_ksc);
        g_mac.CGContextSetRGBFillColor(cg, 1.0, 1.0, 1.0, 1.0);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, kx, cy - 8.0, 16.0, 16.0, 8.0);
        g_mac.CGContextFillPath(cg);
        g_mac.CGContextRestoreGState(cg);
        g_mac.CGContextSetRGBStrokeColor(cg, ac.r, ac.g, ac.b, ac.a);
        g_mac.CGContextSetLineWidth(cg, 1.5);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, kx + 0.75, cy - 7.25, 14.5, 14.5, 7.25);
        g_mac.CGContextStrokePath(cg);
    } else if (el->kind == NUI_KIND_PROGRESS) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : el->progress_val;
        if (t > 0.001 && el->w > 1.0) {
            g_mac.CGContextSaveGState(cg);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextClip(cg);
            NuiColor ac = st->color.set ? fg : nui_hex_u32(0x6366f1, 1.0f);
            g_mac.CGContextSetRGBFillColor(cg, ac.r, ac.g, ac.b, ac.a);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w * t, el->h, radius);
            g_mac.CGContextFillPath(cg);
            g_mac.CGContextRestoreGState(cg);
        }
    } else if (el->kind == NUI_KIND_IMAGE && el->src && el->src[0]) {
        NuiId img = nui_mac_get_image(el->src);
        if (img) {
            g_mac.CGContextSaveGState(cg);
            if (radius > 0.1) {
                g_mac.CGContextBeginPath(cg);
                nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
                g_mac.CGContextClip(cg);
            }
            NuiCGRect dst = { { 0, 0 }, { el->w, el->h } };
            NuiCGRect zero = { { 0, 0 }, { 0, 0 } };
            ((void (*)(NuiId, NuiSel, NuiCGRect, NuiCGRect, int64_t, NuiCGFloat, NuiBool, NuiId))g_mac.objc_msgSend_fn)(
                img, MSEL("drawInRect:fromRect:operation:fraction:respectFlipped:hints:"), dst, zero, 2 /* SourceOver */, 1.0, 1, NULL
            );
            g_mac.CGContextRestoreGState(cg);
        }
    } else if (el->kind == NUI_KIND_CANVAS) {
        g_mac.CGContextSaveGState(cg);
        g_mac.CGContextBeginPath(cg);
        nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
        g_mac.CGContextClip(cg);
        nui_mac_paint_canvas(el, cg);
        g_mac.CGContextRestoreGState(cg);
    } else if ((el->kind == NUI_KIND_TEXT || (el->kind == NUI_KIND_BUTTON && el->child_len == 0)) && el->text && el->text[0]) {
        double inner_w = nui_fmaxd(1.0, el->w - st->pad[1] - st->pad[3]);
        double inner_h = nui_fmaxd(1.0, el->h - st->pad[0] - st->pad[2]);
        int align = st->text_align;
        if (el->kind == NUI_KIND_BUTTON && !st->text_align_set) {
            if (st->justify == NUI_JUSTIFY_START) align = NUI_TEXT_LEFT;
            else if (st->justify == NUI_JUSTIFY_END) align = NUI_TEXT_RIGHT;
            else align = NUI_TEXT_CENTER;
        }
        NuiId astr = nui_mac_make_attr_str(el->text, st->font_size, st->font_weight, st->font_mono, fg, align, st->truncate);
        double ty_off = st->pad[0];
        if (el->kind == NUI_KIND_BUTTON) {
            ty_off = st->pad[0] + nui_fmaxd(0.0, (inner_h - el->text_h) * 0.5);
        }
        NuiCGRect tr = { { st->pad[3], ty_off }, { inner_w, nui_fmaxd(inner_h, el->text_h + 4.0) } };
        msg_void_rect(astr, "drawInRect:", tr);
        msg_void(astr, "release");
    }

    /* 3. Children (with overflow clip & scroll offset) */
    if (el->child_len > 0) {
        int clipped = (st->overflow_x != NUI_OVERFLOW_VISIBLE || st->overflow_y != NUI_OVERFLOW_VISIBLE);
        if (clipped) {
            g_mac.CGContextSaveGState(cg);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, 0, 0, el->w, el->h, radius);
            g_mac.CGContextClip(cg);
        }
        int scrolled = (nui_fabsd(el->scroll_x) > 0.1 || nui_fabsd(el->scroll_y) > 0.1);
        if (scrolled) {
            g_mac.CGContextSaveGState(cg);
            g_mac.CGContextTranslateCTM(cg, -el->scroll_x, -el->scroll_y);
        }
        for (int i = 0; i < el->child_len; i++) {
            nui_mac_paint_elem(win, el->children[i], cg, cs, child_pass);
        }
        if (scrolled) g_mac.CGContextRestoreGState(cg);

        if (st->overflow_y == NUI_OVERFLOW_SCROLL && el->content_h > el->h + 1.0) {
            double ratio = el->h / el->content_h;
            double bar_h = nui_fmaxd(24.0, (el->h - 8.0) * ratio);
            double bar_y = 4.0 + ((el->h - 8.0) - bar_h) * (el->scroll_y / (el->content_h - el->h));
            g_mac.CGContextSetRGBFillColor(cg, is_dark ? 1.0 : 0.0, is_dark ? 1.0 : 0.0, is_dark ? 1.0 : 0.0, 0.24);
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, el->w - 7.0, bar_y, 4.0, bar_h, 2.0);
            g_mac.CGContextFillPath(cg);
        }
        if (clipped) g_mac.CGContextRestoreGState(cg);
    }

    /* 4. Borders (uniform rounded OR per-side straight lines) */
    double bt = st->border_w[0], br = st->border_w[1], bb = st->border_w[2], bl = st->border_w[3];
    if ((bt > 0.0 || br > 0.0 || bb > 0.0 || bl > 0.0) && el->w > 0.5 && el->h > 0.5) {
        double bdr = el->a_bd_r.inited ? el->a_bd_r.cur : st->border_color.r;
        double bdg = el->a_bd_g.inited ? el->a_bd_g.cur : st->border_color.g;
        double bdb = el->a_bd_b.inited ? el->a_bd_b.cur : st->border_color.b;
        double bda = el->a_bd_a.inited ? el->a_bd_a.cur : (st->border_color.set ? st->border_color.a : 0.25);
        g_mac.CGContextSetRGBStrokeColor(cg, bdr, bdg, bdb, bda);
        if (bt == br && br == bb && bb == bl) {
            g_mac.CGContextSetLineWidth(cg, bt);
            double half = bt * 0.5;
            g_mac.CGContextBeginPath(cg);
            nui_cg_add_rrect(cg, half, half, nui_fmaxd(0.0, el->w - bt), nui_fmaxd(0.0, el->h - bt), nui_fmaxd(0.0, radius - half));
            g_mac.CGContextStrokePath(cg);
        } else {
            if (bt > 0.0) { g_mac.CGContextSetLineWidth(cg, bt); g_mac.CGContextBeginPath(cg); g_mac.CGContextMoveToPoint(cg, 0, bt * 0.5); g_mac.CGContextAddLineToPoint(cg, el->w, bt * 0.5); g_mac.CGContextStrokePath(cg); }
            if (br > 0.0) { g_mac.CGContextSetLineWidth(cg, br); g_mac.CGContextBeginPath(cg); g_mac.CGContextMoveToPoint(cg, el->w - br * 0.5, 0); g_mac.CGContextAddLineToPoint(cg, el->w - br * 0.5, el->h); g_mac.CGContextStrokePath(cg); }
            if (bb > 0.0) { g_mac.CGContextSetLineWidth(cg, bb); g_mac.CGContextBeginPath(cg); g_mac.CGContextMoveToPoint(cg, 0, el->h - bb * 0.5); g_mac.CGContextAddLineToPoint(cg, el->w, el->h - bb * 0.5); g_mac.CGContextStrokePath(cg); }
            if (bl > 0.0) { g_mac.CGContextSetLineWidth(cg, bl); g_mac.CGContextBeginPath(cg); g_mac.CGContextMoveToPoint(cg, bl * 0.5, 0); g_mac.CGContextAddLineToPoint(cg, bl * 0.5, el->h); g_mac.CGContextStrokePath(cg); }
        }
    }

    if (pushed_layer) g_mac.CGContextEndTransparencyLayer(cg);
    g_mac.CGContextRestoreGState(cg);
}

/* ---------- Objective-C Method Implementations for Custom Classes ---------- */

static NuiBool mac_root_is_flipped(NuiId self, NuiSel _cmd) { (void)self; (void)_cmd; return 1; }
static NuiBool mac_root_accepts_first_responder(NuiId self, NuiSel _cmd) { (void)self; (void)_cmd; return 1; }

static void mac_root_draw_rect(NuiId self, NuiSel _cmd, NuiCGRect dirty) {
    (void)_cmd; (void)dirty;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    nui_win_prepare_frame(win);
    NuiId ctx_obj = msg_id(MCLS("NSGraphicsContext"), "currentContext");
    if (!ctx_obj) return;
    void *cg = (void *)msg_id(ctx_obj, "CGContext");
    if (!cg) return;
    g_mac.CGContextSetAllowsAntialiasing(cg, 1);
    g_mac.CGContextSetShouldAntialias(cg, 1);
    g_mac.CGContextSetAllowsFontSmoothing(cg, 1);
    g_mac.CGContextSetShouldSmoothFonts(cg, 1);
    void *cs = g_mac.CGColorSpaceCreateDeviceRGB();
    if (win->root) nui_mac_paint_elem(win, win->root, cg, cs, 0);
    g_mac.CGColorSpaceRelease(cs);
}

static NuiId mac_overlay_hit_test(NuiId self, NuiSel _cmd, NuiCGPoint pt) {
    (void)self; (void)_cmd; (void)pt;
    return NULL; /* Pass pointer events cleanly to underlying WKWebView or GraceRootView */
}

static void mac_overlay_draw_rect(NuiId self, NuiSel _cmd, NuiCGRect dirty) {
    (void)_cmd; (void)dirty;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_ov_win);
    if (!win || !win->root) return;
    NuiId ctx_obj = msg_id(MCLS("NSGraphicsContext"), "currentContext");
    if (!ctx_obj) return;
    void *cg = (void *)msg_id(ctx_obj, "CGContext");
    if (!cg) return;
    g_mac.CGContextSetAllowsAntialiasing(cg, 1);
    g_mac.CGContextSetShouldAntialias(cg, 1);
    void *cs = g_mac.CGColorSpaceCreateDeviceRGB();
    nui_mac_paint_elem(win, win->root, cg, cs, 1);
    g_mac.CGColorSpaceRelease(cs);
}

static NuiCGPoint mac_event_loc(NuiId view, NuiId ev) {
    NuiCGPoint loc = msg_point(ev, "locationInWindow");
    return msg_point_pt_id(view, "convertPoint:fromView:", loc, NULL);
}

static void mac_root_mouse_down(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    NuiCGPoint pt = mac_event_loc(self, ev);
    nui_dispatch_pointer_down(win, pt.x, pt.y);
}

static void mac_root_mouse_up(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    NuiCGPoint pt = mac_event_loc(self, ev);
    nui_dispatch_pointer_up(win, pt.x, pt.y);
}

static void mac_root_mouse_dragged(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    NuiCGPoint pt = mac_event_loc(self, ev);
    nui_dispatch_hover(win, pt.x, pt.y);
}

static void mac_root_mouse_moved(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    NuiCGPoint pt = mac_event_loc(self, ev);
    nui_dispatch_hover(win, pt.x, pt.y);
    if (win->hovered_el && win->hovered_el->style.cursor_pointer) {
        msg_void(msg_id(MCLS("NSCursor"), "pointingHandCursor"), "set");
    } else {
        msg_void(msg_id(MCLS("NSCursor"), "arrowCursor"), "set");
    }
}

static void mac_root_mouse_exited(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd; (void)ev;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (win) nui_dispatch_hover(win, -1e6, -1e6);
}

static void mac_root_scroll_wheel(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    NuiCGPoint pt = mac_event_loc(self, ev);
    double dx = -msg_f64(ev, "scrollingDeltaX");
    double dy = -msg_f64(ev, "scrollingDeltaY");
    if (!msg_bool(ev, "hasPreciseScrollingDeltas")) { dx *= 14.0; dy *= 14.0; }
    nui_dispatch_scroll(win, pt.x, pt.y, dx, dy);
}

static int64_t mac_map_mods(uint64_t f) {
    int64_t m = 0;
    if (f & (1ULL << 17)) m |= 1; /* Shift */
    if (f & (1ULL << 18)) m |= 2; /* Control */
    if (f & (1ULL << 19)) m |= 4; /* Option/Alt */
    if (f & (1ULL << 20)) m |= 8; /* Command/Meta */
    return m;
}

static void mac_root_key_down(NuiId self, NuiSel _cmd, NuiId ev) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win);
    if (!win) return;
    uint16_t kc = (uint16_t)msg_i64(ev, "keyCode");
    uint64_t mods = (uint64_t)msg_i64(ev, "modifierFlags");
    NuiId chars = msg_id(ev, "charactersIgnoringModifiers");
    const char *cs = chars ? msg_cstr(chars, "UTF8String") : "";
    const char *kn = cs ? cs : "";
    if (kc == 36 || kc == 76) kn = "Enter";
    else if (kc == 53) kn = "Escape";
    else if (kc == 48) kn = "Tab";
    else if (kc == 51) kn = "Backspace";
    else if (kc == 126) kn = "ArrowUp";
    else if (kc == 125) kn = "ArrowDown";
    else if (kc == 123) kn = "ArrowLeft";
    else if (kc == 124) kn = "ArrowRight";
    nui_dispatch_key(win, kn, cs ? cs : "", mac_map_mods(mods), 1);
}

static void mac_win_did_resize(NuiId self, NuiSel _cmd, NuiId notif) {
    (void)_cmd; (void)notif;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win_d);
    if (!win || !win->plat_view) return;
    NuiCGRect b = msg_rect(win->plat_view, "bounds");
    if (b.size.width > 0) win->width = (int64_t)b.size.width;
    if (b.size.height > 0) win->height = (int64_t)b.size.height;
    win->scale = msg_f64(win->plat_win, "backingScaleFactor");
    if (win->scale <= 0.0) win->scale = 1.0;
    win->layout_dirty = 1;
    nui_win_prepare_frame(win);
    msg_void_bool(win->plat_view, "setNeedsDisplay:", 1);
}

static void mac_win_will_close(NuiId self, NuiSel _cmd, NuiId notif) {
    (void)_cmd; (void)notif;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_win_d);
    if (!win) return;
    win->closed = 1;
    if (win->on_close_cb) nui_call_closure0(win->on_close_cb);
    if (win->app) {
        int any_open = 0;
        for (int i = 0; i < win->app->win_len; i++) {
            if (win->app->windows[i] && !win->app->windows[i]->closed) any_open = 1;
        }
        if (!any_open) msg_void_id(msg_id(MCLS("NSApplication"), "sharedApplication"), "terminate:", NULL);
    }
}

static void mac_ctrl_text_changed(NuiId self, NuiSel _cmd, NuiId notif) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_ctrl_win);
    NuiElem *el = *(NuiElem **)((char *)self + g_mac_iv_elem);
    if (!win || !el) return;
    NuiId obj = msg_id(notif, "object");
    if (!obj) return;
    NuiId ns_val = msg_id(obj, "stringValue");
    if (!ns_val) ns_val = msg_id(obj, "string");
    const char *s = ns_val ? msg_cstr(ns_val, "UTF8String") : "";
    nui_dispatch_input_change(win, el, s ? s : "");
}

static void mac_ctrl_text_did_end(NuiId self, NuiSel _cmd, NuiId notif) {
    (void)_cmd; (void)notif;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_ctrl_win);
    NuiElem *el = *(NuiElem **)((char *)self + g_mac_iv_elem);
    if (win && el) nui_dispatch_input_submit(win, el);
}

static void mac_wk_did_receive_msg(NuiId self, NuiSel _cmd, NuiId ucc, NuiId msg) {
    (void)_cmd; (void)ucc;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_wk_win);
    NuiElem *el = *(NuiElem **)((char *)self + g_mac_iv_wk_el);
    if (!win || !el || !msg) return;
    NuiId body = msg_id(msg, "body");
    NuiId desc = body ? msg_id(body, "description") : NULL;
    const char *s = desc ? msg_cstr(desc, "UTF8String") : "";
    nui_dispatch_webview_message(win, el, s ? s : "");
}

static void mac_anim_timer_fire(NuiId self, NuiSel _cmd, NuiId timer) {
    (void)_cmd;
    NuiWindow *win = *(NuiWindow **)((char *)self + g_mac_iv_tmr);
    if (!win || win->closed) { msg_void(timer, "invalidate"); return; }
    int more = nui_win_tick_animations(win, 16.0);
    if (!more) {
        win->anim_tick_active = 0;
        win->plat_aux = NULL;
        msg_void(timer, "invalidate");
    }
}

static void mac_user_timer_fire(NuiId self, NuiSel _cmd, NuiId timer) {
    (void)_cmd;
    NuiTimer *t = *(NuiTimer **)((char *)self + g_mac_iv_tmr);
    if (!t || t->cancelled) { msg_void(timer, "invalidate"); return; }
    if (!t->repeating) {
        t->cancelled = 1;
        t->plat_handle = NULL;
        msg_void(timer, "invalidate");
    }
    nui_call_closure0(t->cb);
    if (t->app) {
        for (int i = 0; i < t->app->win_len; i++) {
            NuiWindow *w = t->app->windows[i];
            if (w && !w->closed && w->dirty && w->plat_view) {
                nui_win_prepare_frame(w);
                nui_plat_win_request_redraw(w);
            }
        }
    }
}

static void nui_mac_register_classes(void) {
    if (g_mac_root_view_cls) return;

    /* 1. GraceRootView : NSView */
    g_mac_root_view_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSView"), "GraceRootView", 0);
    g_mac.class_addIvar(g_mac_root_view_cls, "graceWin", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("isFlipped"), (void *)mac_root_is_flipped, "c@:");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("acceptsFirstResponder"), (void *)mac_root_accepts_first_responder, "c@:");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("drawRect:"), (void *)mac_root_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("mouseDown:"), (void *)mac_root_mouse_down, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("mouseUp:"), (void *)mac_root_mouse_up, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("mouseDragged:"), (void *)mac_root_mouse_dragged, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("mouseMoved:"), (void *)mac_root_mouse_moved, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("mouseExited:"), (void *)mac_root_mouse_exited, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("scrollWheel:"), (void *)mac_root_scroll_wheel, "v@:@");
    g_mac.class_addMethod(g_mac_root_view_cls, MSEL("keyDown:"), (void *)mac_root_key_down, "v@:@");
    g_mac.objc_registerClassPair(g_mac_root_view_cls);
    g_mac_iv_win = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_root_view_cls, "graceWin"));

    /* 1b. GraceOverlayView : NSView (renders z_index > 0 overlays cleanly above WKWebView!) */
    g_mac_overlay_view_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSView"), "GraceOverlayView", 0);
    g_mac.class_addIvar(g_mac_overlay_view_cls, "graceWin", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_overlay_view_cls, MSEL("isFlipped"), (void *)mac_root_is_flipped, "c@:");
    g_mac.class_addMethod(g_mac_overlay_view_cls, MSEL("hitTest:"), (void *)mac_overlay_hit_test, "@@:{CGPoint=dd}");
    g_mac.class_addMethod(g_mac_overlay_view_cls, MSEL("drawRect:"), (void *)mac_overlay_draw_rect, "v@:{CGRect={CGPoint=dd}{CGSize=dd}}");
    g_mac.objc_registerClassPair(g_mac_overlay_view_cls);
    g_mac_iv_ov_win = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_overlay_view_cls, "graceWin"));

    /* 2. GraceWindowDelegate : NSObject */
    g_mac_win_del_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSObject"), "GraceWindowDelegate", 0);
    g_mac.class_addIvar(g_mac_win_del_cls, "graceWin", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_win_del_cls, MSEL("windowDidResize:"), (void *)mac_win_did_resize, "v@:@");
    g_mac.class_addMethod(g_mac_win_del_cls, MSEL("windowWillClose:"), (void *)mac_win_will_close, "v@:@");
    g_mac.objc_registerClassPair(g_mac_win_del_cls);
    g_mac_iv_win_d = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_win_del_cls, "graceWin"));

    /* 3. GraceControlDelegate : NSObject */
    g_mac_ctrl_del_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSObject"), "GraceControlDelegate", 0);
    g_mac.class_addIvar(g_mac_ctrl_del_cls, "graceWin", sizeof(void *), 3, "^v");
    g_mac.class_addIvar(g_mac_ctrl_del_cls, "graceElem", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_ctrl_del_cls, MSEL("controlTextDidChange:"), (void *)mac_ctrl_text_changed, "v@:@");
    g_mac.class_addMethod(g_mac_ctrl_del_cls, MSEL("controlTextDidEndEditing:"), (void *)mac_ctrl_text_did_end, "v@:@");
    g_mac.class_addMethod(g_mac_ctrl_del_cls, MSEL("textDidChange:"), (void *)mac_ctrl_text_changed, "v@:@");
    g_mac.objc_registerClassPair(g_mac_ctrl_del_cls);
    g_mac_iv_ctrl_win = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_ctrl_del_cls, "graceWin"));
    g_mac_iv_elem = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_ctrl_del_cls, "graceElem"));

    /* 4. GraceWKMessageHandler : NSObject */
    g_mac_wk_handler_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSObject"), "GraceWKMessageHandler", 0);
    g_mac.class_addIvar(g_mac_wk_handler_cls, "graceWin", sizeof(void *), 3, "^v");
    g_mac.class_addIvar(g_mac_wk_handler_cls, "graceElem", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_wk_handler_cls, MSEL("userContentController:didReceiveScriptMessage:"), (void *)mac_wk_did_receive_msg, "v@:@@");
    g_mac.objc_registerClassPair(g_mac_wk_handler_cls);
    g_mac_iv_wk_win = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_wk_handler_cls, "graceWin"));
    g_mac_iv_wk_el  = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_wk_handler_cls, "graceElem"));

    /* 5. GraceTimerTarget : NSObject */
    g_mac_timer_cls = g_mac.objc_allocateClassPair(g_mac.objc_getClass("NSObject"), "GraceTimerTarget", 0);
    g_mac.class_addIvar(g_mac_timer_cls, "gracePtr", sizeof(void *), 3, "^v");
    g_mac.class_addMethod(g_mac_timer_cls, MSEL("animTick:"), (void *)mac_anim_timer_fire, "v@:@");
    g_mac.class_addMethod(g_mac_timer_cls, MSEL("userTick:"), (void *)mac_user_timer_fire, "v@:@");
    g_mac.objc_registerClassPair(g_mac_timer_cls);
    g_mac_iv_tmr = g_mac.ivar_getOffset(g_mac.class_getInstanceVariable(g_mac_timer_cls, "gracePtr"));
}

/* ---------- Native Hosted Subviews (NSTextField, NSTextView, WKWebView) ---------- */

static void nui_mac_sync_natives_rec(NuiWindow *win, NuiElem *el) {
    if (!win || !el || !win->plat_view) return;
    NuiId root_view = (NuiId)win->plat_view;

    if (el->kind == NUI_KIND_INPUT) {
        if (!el->native_widget) {
            NuiId cls = MCLS(el->is_password ? "NSSecureTextField" : "NSTextField");
            NuiId tf = msg_id_rect(msg_id(cls, "alloc"), "initWithFrame:", (NuiCGRect){ { el->abs_x, el->abs_y }, { el->w, el->h } });
            msg_void_bool(tf, "setBordered:", 0);
            msg_void_bool(tf, "setBezeled:", 0);
            msg_void_bool(tf, "setDrawsBackground:", 0);
            msg_void_i64(tf, "setFocusRingType:", 1); /* NSFocusRingTypeNone */
            msg_void_bool(tf, "setEditable:", 1);
            msg_void_bool(tf, "setSelectable:", 1);
            NuiId del = msg_id(msg_id((NuiId)g_mac_ctrl_del_cls, "alloc"), "init");
            *(NuiWindow **)((char *)del + g_mac_iv_ctrl_win) = win;
            *(NuiElem **)((char *)del + g_mac_iv_elem) = el;
            msg_void_id(tf, "setDelegate:", del);
            msg_void_id(root_view, "addSubview:", tf);
            el->native_widget = tf;
            el->native_aux = del;
        }
        NuiId tf = (NuiId)el->native_widget;
        msg_void_id(tf, "setFont:", nui_nsfont(el->style.font_size, el->style.font_weight, el->style.font_mono));
        msg_void_id(tf, "setTextColor:", nui_nscolor(el->style.color.r, el->style.color.g, el->style.color.b, el->style.color.a));
        if (el->placeholder) msg_void_id(tf, "setPlaceholderString:", nui_nsstr(el->placeholder));
        NuiId cur = msg_id(tf, "stringValue");
        const char *cs = cur ? msg_cstr(cur, "UTF8String") : "";
        if (el->value && (!cs || strcmp(cs, el->value) != 0)) {
            msg_void_id(tf, "setStringValue:", nui_nsstr(el->value));
        }
        int hidden = (el->style.display == NUI_DISPLAY_NONE || el->w <= 1.0 || el->h <= 1.0);
        msg_void_bool(tf, "setHidden:", hidden ? 1 : 0);
        if (!hidden) {
            double ty = el->abs_y + nui_fmaxd(2.0, (el->h - (el->style.font_size * 1.45)) * 0.5);
            msg_void_rect(tf, "setFrame:", (NuiCGRect){ { el->abs_x + 8.0, ty }, { nui_fmaxd(1.0, el->w - 16.0), nui_fmaxd(18.0, el->h - 6.0) } });
        }
    } else if (el->kind == NUI_KIND_TEXTAREA) {
        if (!el->native_widget) {
            NuiCGRect fr = { { el->abs_x, el->abs_y }, { nui_fmaxd(40.0, el->w), nui_fmaxd(40.0, el->h) } };
            NuiId sv = msg_id_rect(msg_id(MCLS("NSScrollView"), "alloc"), "initWithFrame:", fr);
            msg_void_bool(sv, "setDrawsBackground:", 0);
            msg_void_bool(sv, "setHasVerticalScroller:", 1);
            NuiId tv = msg_id_rect(msg_id(MCLS("NSTextView"), "alloc"), "initWithFrame:", (NuiCGRect){ { 0, 0 }, { fr.size.width, fr.size.height } });
            msg_void_bool(tv, "setDrawsBackground:", 0);
            msg_void_bool(tv, "setRichText:", 0);
            NuiId del = msg_id(msg_id((NuiId)g_mac_ctrl_del_cls, "alloc"), "init");
            *(NuiWindow **)((char *)del + g_mac_iv_ctrl_win) = win;
            *(NuiElem **)((char *)del + g_mac_iv_elem) = el;
            msg_void_id(tv, "setDelegate:", del);
            msg_void_id(sv, "setDocumentView:", tv);
            msg_void_id(root_view, "addSubview:", sv);
            el->native_widget = sv;
            el->native_aux = tv;
        }
        NuiId sv = (NuiId)el->native_widget;
        NuiId tv = (NuiId)el->native_aux;
        msg_void_id(tv, "setFont:", nui_nsfont(el->style.font_size, el->style.font_weight, el->style.font_mono));
        msg_void_id(tv, "setTextColor:", nui_nscolor(el->style.color.r, el->style.color.g, el->style.color.b, el->style.color.a));
        NuiId cur = msg_id(tv, "string");
        const char *cs = cur ? msg_cstr(cur, "UTF8String") : "";
        if (el->value && (!cs || strcmp(cs, el->value) != 0)) {
            msg_void_id(tv, "setString:", nui_nsstr(el->value));
        }
        int hidden = (el->style.display == NUI_DISPLAY_NONE || el->w <= 1.0 || el->h <= 1.0);
        msg_void_bool(sv, "setHidden:", hidden ? 1 : 0);
        if (!hidden) {
            msg_void_rect(sv, "setFrame:", (NuiCGRect){ { el->abs_x + 4.0, el->abs_y + 4.0 }, { nui_fmaxd(1.0, el->w - 8.0), nui_fmaxd(1.0, el->h - 8.0) } });
        }
    } else if (el->kind == NUI_KIND_WEBVIEW) {
        if (!el->native_widget && nui_mac_load_webkit()) {
            NuiId cfg = msg_id(msg_id(MCLS("WKWebViewConfiguration"), "alloc"), "init");
            NuiId ucc = msg_id(cfg, "userContentController");
            NuiId handler = msg_id(msg_id((NuiId)g_mac_wk_handler_cls, "alloc"), "init");
            *(NuiWindow **)((char *)handler + g_mac_iv_wk_win) = win;
            *(NuiElem **)((char *)handler + g_mac_iv_wk_el) = el;
            msg_void_id_id(ucc, "addScriptMessageHandler:name:", handler, nui_nsstr("grace"));
            const char *shim = "window.grace={postMessage:function(m){window.webkit.messageHandlers.grace.postMessage(String(m));}};";
            NuiId us = ((NuiId (*)(NuiId, NuiSel, NuiId, int64_t, NuiBool))g_mac.objc_msgSend_fn)(
                msg_id(MCLS("WKUserScript"), "alloc"), MSEL("initWithSource:injectionTime:forMainFrameOnly:"),
                nui_nsstr(shim), 0 /* AtDocumentStart */, 0
            );
            msg_void_id(ucc, "addUserScript:", us);
            msg_void(us, "release");

            NuiCGRect fr = { { el->abs_x, el->abs_y }, { nui_fmaxd(1.0, el->w), nui_fmaxd(1.0, el->h) } };
            NuiId wv = ((NuiId (*)(NuiId, NuiSel, NuiCGRect, NuiId))g_mac.objc_msgSend_fn)(
                msg_id(MCLS("WKWebView"), "alloc"), MSEL("initWithFrame:configuration:"), fr, cfg
            );
            msg_void_bool(wv, "setWantsLayer:", 1);
            NuiId no_num = ((NuiId (*)(NuiId, NuiSel, NuiBool))g_mac.objc_msgSend_fn)(
                MCLS("NSNumber"), MSEL("numberWithBool:"), 0
            );
            if (no_num) msg_void_id_id(wv, "setValue:forKey:", no_num, nui_nsstr("drawsBackground"));
            msg_void_id(root_view, "addSubview:", wv);
            msg_void(cfg, "release");
            el->native_widget = wv;
            el->native_aux = handler;
        }
        if (el->native_widget) {
            NuiId wv = (NuiId)el->native_widget;
            NuiId layer = msg_id(wv, "layer");
            if (layer) {
                double rad = el->style.radius_full ? nui_fmind(el->w, el->h) * 0.5 : el->style.radius;
                msg_void_f64(layer, "setCornerRadius:", rad);
                msg_void_bool(layer, "setMasksToBounds:", rad > 0.1 ? 1 : 0);
            }
            if (el->html && el->html[0] && (!el->last_loaded_html || strcmp(el->last_loaded_html, el->html) != 0)) {
                nui_set_str(&el->last_loaded_html, el->html);
                NuiId base = msg_id_id(MCLS("NSURL"), "URLWithString:", nui_nsstr("https://grace.local/"));
                msg_id_id_id(wv, "loadHTMLString:baseURL:", nui_nsstr(el->html), base);
            } else if (el->url && el->url[0] && (!el->last_loaded_url || strcmp(el->last_loaded_url, el->url) != 0)) {
                nui_set_str(&el->last_loaded_url, el->url);
                NuiId nsurl = msg_id_id(MCLS("NSURL"), "URLWithString:", nui_nsstr(el->url));
                if (nsurl) {
                    NuiId req = msg_id_id(MCLS("NSURLRequest"), "requestWithURL:", nsurl);
                    msg_id_id(wv, "loadRequest:", req);
                }
            }
            int hidden = (el->style.display == NUI_DISPLAY_NONE || el->w <= 1.0 || el->h <= 1.0);
            msg_void_bool(wv, "setHidden:", hidden ? 1 : 0);
            if (!hidden) {
                double it = el->parent ? el->parent->style.border_w[0] : 0.0;
                double ir = el->parent ? el->parent->style.border_w[1] : 0.0;
                double ib = el->parent ? el->parent->style.border_w[2] : 0.0;
                double il = el->parent ? el->parent->style.border_w[3] : 0.0;
                msg_void_rect(wv, "setFrame:", (NuiCGRect){
                    { el->abs_x + il, el->abs_y + it },
                    { nui_fmaxd(1.0, el->w - il - ir), nui_fmaxd(1.0, el->h - it - ib) }
                });
            }
        }
    }

    for (int i = 0; i < el->child_len; i++) {
        nui_mac_sync_natives_rec(win, el->children[i]);
    }
}

/* ---------- Native macOS Menubar (Cmd+Q / Cmd+C / Cmd+V / Cmd+X / Cmd+A) ---------- */

static void nui_mac_setup_menubar(NuiApp *app) {
    NuiId nsapp = msg_id(MCLS("NSApplication"), "sharedApplication");
    NuiId menubar = msg_id(msg_id(MCLS("NSMenu"), "alloc"), "init");

    /* App menu */
    NuiId app_item = msg_id(msg_id(MCLS("NSMenuItem"), "alloc"), "init");
    msg_void_id(menubar, "addItem:", app_item);
    NuiId app_menu = msg_id(msg_id(MCLS("NSMenu"), "alloc"), "init");
    char qtitle[128];
    snprintf(qtitle, sizeof(qtitle), "Quit %s", app && app->name ? app->name : "Grace");
    NuiId quit_item = ((NuiId (*)(NuiId, NuiSel, NuiId, NuiSel, NuiId))g_mac.objc_msgSend_fn)(
        msg_id(MCLS("NSMenuItem"), "alloc"), MSEL("initWithTitle:action:keyEquivalent:"),
        nui_nsstr(qtitle), MSEL("terminate:"), nui_nsstr("q")
    );
    msg_void_id(app_menu, "addItem:", quit_item);
    msg_void_id(app_item, "setSubmenu:", app_menu);

    /* Edit menu for standard native text shortcuts */
    NuiId edit_item = msg_id(msg_id(MCLS("NSMenuItem"), "alloc"), "init");
    msg_void_id(menubar, "addItem:", edit_item);
    NuiId edit_menu = msg_id_id(msg_id(MCLS("NSMenu"), "alloc"), "initWithTitle:", nui_nsstr("Edit"));
    const char *ed_titles[5] = { "Cut", "Copy", "Paste", "Select All", "Undo" };
    const char *ed_sels[5]   = { "cut:", "copy:", "paste:", "selectAll:", "undo:" };
    const char *ed_keys[5]   = { "x", "c", "v", "a", "z" };
    for (int i = 0; i < 5; i++) {
        NuiId it = ((NuiId (*)(NuiId, NuiSel, NuiId, NuiSel, NuiId))g_mac.objc_msgSend_fn)(
            msg_id(MCLS("NSMenuItem"), "alloc"), MSEL("initWithTitle:action:keyEquivalent:"),
            nui_nsstr(ed_titles[i]), MSEL(ed_sels[i]), nui_nsstr(ed_keys[i])
        );
        msg_void_id(edit_menu, "addItem:", it);
    }
    msg_void_id(edit_item, "setSubmenu:", edit_menu);
    msg_void_id(nsapp, "setMainMenu:", menubar);
}

/* ---------- Platform Hook Implementations (macOS AppKit) ---------- */

static const char *nui_plat_name(void) {
    return nui_mac_load_libs() ? "appkit" : "headless";
}

static int nui_plat_webview_available(void) {
    return nui_mac_load_libs() && nui_mac_load_webkit();
}

static int nui_plat_app_init(NuiApp *app) {
    if (!nui_mac_load_libs()) return 0;
    nui_mac_register_classes();
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId nsapp = msg_id(MCLS("NSApplication"), "sharedApplication");
    msg_bool_id(nsapp, "setActivationPolicy:", (NuiId)0); /* NSApplicationActivationPolicyRegular */
    nui_mac_setup_menubar(app);
    app->plat_app = nsapp;
    g_mac.objc_autoreleasePoolPop(pool);
    return 1;
}

static int nui_plat_app_run(NuiApp *app) {
    if (!app || !app->plat_app || !g_mac.ok) return 0;
    void *pool = g_mac.objc_autoreleasePoolPush();
    for (int i = 0; i < app->win_len; i++) {
        if (app->windows[i] && !app->windows[i]->plat_win) {
            nui_plat_win_create(app->windows[i]);
        }
    }
    msg_void_bool((NuiId)app->plat_app, "activateIgnoringOtherApps:", 1);
    msg_void((NuiId)app->plat_app, "run");
    g_mac.objc_autoreleasePoolPop(pool);
    return 0;
}

static void nui_plat_app_quit(NuiApp *app) {
    if (app && app->plat_app && g_mac.ok) {
        msg_void_id((NuiId)app->plat_app, "terminate:", NULL);
    }
}

static int nui_plat_is_dark(NuiApp *app) {
    (void)app;
    if (!nui_mac_load_libs()) return 1;
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId nsapp = msg_id(MCLS("NSApplication"), "sharedApplication");
    NuiId eff = nsapp ? msg_id(nsapp, "effectiveAppearance") : NULL;
    NuiId name = eff ? msg_id(eff, "name") : NULL;
    const char *cs = name ? msg_cstr(name, "UTF8String") : NULL;
    int dark = (cs && strstr(cs, "Dark") != NULL) ? 1 : 0;
    g_mac.objc_autoreleasePoolPop(pool);
    return dark;
}

static char *nui_plat_clipboard_get(NuiApp *app) {
    if (!nui_mac_load_libs() || !g_mac.kNSPasteboardTypeString) {
        return nui_strdup(app && app->headless_clipboard ? app->headless_clipboard : "");
    }
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId pb = msg_id(MCLS("NSPasteboard"), "generalPasteboard");
    NuiId s = pb ? msg_id_id(pb, "stringForType:", *g_mac.kNSPasteboardTypeString) : NULL;
    const char *cs = s ? msg_cstr(s, "UTF8String") : "";
    char *out = nui_strdup(cs);
    g_mac.objc_autoreleasePoolPop(pool);
    return out;
}

static void nui_plat_clipboard_set(NuiApp *app, const char *text) {
    (void)app;
    if (!nui_mac_load_libs() || !g_mac.kNSPasteboardTypeString) return;
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId pb = msg_id(MCLS("NSPasteboard"), "generalPasteboard");
    if (pb) {
        msg_i64(pb, "clearContents");
        msg_void_id_id(pb, "setString:forType:", nui_nsstr(text ? text : ""), *g_mac.kNSPasteboardTypeString);
    }
    g_mac.objc_autoreleasePoolPop(pool);
}

static int nui_plat_open_url(const char *url) {
    if (!url || !url[0] || !nui_mac_load_libs()) return 0;
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId ws = msg_id(MCLS("NSWorkspace"), "sharedWorkspace");
    NuiId u = msg_id_id(MCLS("NSURL"), "URLWithString:", nui_nsstr(url));
    NuiBool ok = (ws && u) ? msg_bool_id(ws, "openURL:", u) : 0;
    g_mac.objc_autoreleasePoolPop(pool);
    return ok ? 1 : 0;
}

static void nui_mac_sync_appearance(NuiWindow *win) {
    if (!win || !win->plat_win || !g_mac.ok) return;
    int dark = nui_win_effective_dark(win);
    NuiId ap_name = nui_nsstr(dark ? "NSAppearanceNameDarkAqua" : "NSAppearanceNameAqua");
    NuiId ap = msg_id_id(MCLS("NSAppearance"), "appearanceNamed:", ap_name);
    if (ap) msg_void_id((NuiId)win->plat_win, "setAppearance:", ap);
}

static void nui_plat_win_create(NuiWindow *win) {
    if (!win || !g_mac.ok) return;
    nui_mac_register_classes();
    uint64_t mask = 0;
    if (win->decorated && win->titlebar_style != 2) {
        mask = (1ULL << 0) | (1ULL << 1) | (1ULL << 2); /* Titled | Closable | Miniaturizable */
        if (win->resizable) mask |= (1ULL << 3);         /* Resizable */
        if (win->titlebar_style == 1) mask |= (1ULL << 15); /* FullSizeContentView */
    }
    NuiCGRect rect = { { 120.0, 120.0 }, { (double)win->width, (double)win->height } };
    NuiId nswin = ((NuiId (*)(NuiId, NuiSel, NuiCGRect, uint64_t, uint64_t, NuiBool))g_mac.objc_msgSend_fn)(
        msg_id(MCLS("NSWindow"), "alloc"), MSEL("initWithContentRect:styleMask:backing:defer:"),
        rect, mask, 2 /* NSBackingStoreBuffered */, 0
    );
    win->plat_win = nswin;
    msg_void_id(nswin, "setTitle:", nui_nsstr(win->title ? win->title : "Grace App"));
    msg_void_bool(nswin, "setAcceptsMouseMovedEvents:", 1);
    if (win->titlebar_style == 1) msg_void_bool(nswin, "setTitlebarAppearsTransparent:", 1);
    if (win->min_w > 0 || win->min_h > 0) {
        msg_void_size(nswin, "setContentMinSize:", (NuiCGSize){ (double)win->min_w, (double)win->min_h });
    }
    if (win->max_w > 0 || win->max_h > 0) {
        msg_void_size(nswin, "setContentMaxSize:", (NuiCGSize){ (double)win->max_w, (double)win->max_h });
    }

    NuiId view = msg_id_rect(msg_id((NuiId)g_mac_root_view_cls, "alloc"), "initWithFrame:", (NuiCGRect){ { 0, 0 }, { (double)win->width, (double)win->height } });
    *(NuiWindow **)((char *)view + g_mac_iv_win) = win;
    msg_void_bool(view, "setWantsLayer:", 1);
    msg_void_i64(view, "setAutoresizingMask:", 2 | 16); /* WidthSizable | HeightSizable */

    /* Attach NSTrackingArea for hover / cursor tracking */
    uint64_t opts = 0x01 | 0x02 | 0x20 | 0x200; /* MouseEnteredAndExited | MouseMoved | ActiveInKeyWindow | InVisibleRect */
    NuiId ta = ((NuiId (*)(NuiId, NuiSel, NuiCGRect, uint64_t, NuiId, NuiId))g_mac.objc_msgSend_fn)(
        msg_id(MCLS("NSTrackingArea"), "alloc"), MSEL("initWithRect:options:owner:userInfo:"),
        (NuiCGRect){ { 0, 0 }, { (double)win->width, (double)win->height } }, opts, view, NULL
    );
    msg_void_id(view, "addTrackingArea:", ta);
    msg_void(ta, "release");

    NuiId wdel = msg_id(msg_id((NuiId)g_mac_win_del_cls, "alloc"), "init");
    *(NuiWindow **)((char *)wdel + g_mac_iv_win_d) = win;
    msg_void_id(nswin, "setDelegate:", wdel);
    msg_void_id(nswin, "setContentView:", view);
    win->plat_view = view;
    win->scale = msg_f64(nswin, "backingScaleFactor");
    if (win->scale <= 0.0) win->scale = 1.0;

    /* Topmost transparent overlay view for z_index > 0 modals/badges above WKWebView */
    NuiId ov = msg_id_rect(msg_id((NuiId)g_mac_overlay_view_cls, "alloc"), "initWithFrame:", (NuiCGRect){ { 0, 0 }, { (double)win->width, (double)win->height } });
    *(NuiWindow **)((char *)ov + g_mac_iv_ov_win) = win;
    msg_void_bool(ov, "setWantsLayer:", 1);
    NuiId ov_layer = msg_id(ov, "layer");
    if (ov_layer) msg_void_f64(ov_layer, "setZPosition:", 1000.0);
    msg_void_i64(ov, "setAutoresizingMask:", 2 | 16);
    msg_void_id(view, "addSubview:", ov);

    nui_mac_sync_appearance(win);
    msg_void(nswin, "center");
    nui_win_prepare_frame(win);
    msg_void_id(nswin, "makeKeyAndOrderFront:", NULL);
    msg_bool_id(nswin, "makeFirstResponder:", view);
}

static void nui_plat_win_update_meta(NuiWindow *win) {
    if (!win || !win->plat_win || !g_mac.ok) return;
    nui_mac_sync_appearance(win);
    msg_void_id((NuiId)win->plat_win, "setTitle:", nui_nsstr(win->title ? win->title : "Grace App"));
    msg_void_size((NuiId)win->plat_win, "setContentSize:", (NuiCGSize){ (double)win->width, (double)win->height });
    if (win->min_w > 0 || win->min_h > 0) {
        msg_void_size((NuiId)win->plat_win, "setContentMinSize:", (NuiCGSize){ (double)win->min_w, (double)win->min_h });
    }
    if (win->max_w > 0 || win->max_h > 0) {
        msg_void_size((NuiId)win->plat_win, "setContentMaxSize:", (NuiCGSize){ (double)win->max_w, (double)win->max_h });
    }
}

static void nui_plat_win_request_redraw(NuiWindow *win) {
    if (win && win->plat_view && g_mac.ok) {
        nui_mac_sync_appearance(win);
        msg_void_bool((NuiId)win->plat_view, "setNeedsDisplay:", 1);
        NuiId subs = msg_id((NuiId)win->plat_view, "subviews");
        int64_t cnt = subs ? msg_i64(subs, "count") : 0;
        if (cnt > 0) {
            NuiId last = ((NuiId (*)(NuiId, NuiSel, int64_t))g_mac.objc_msgSend_fn)(subs, MSEL("objectAtIndex:"), cnt - 1);
            if (last) msg_void_bool(last, "setNeedsDisplay:", 1);
        }
    }
}

static void nui_plat_win_ensure_anim(NuiWindow *win) {
    if (!win || !win->plat_view || win->anim_tick_active || !g_mac.ok) return;
    win->anim_tick_active = 1;
    NuiId tgt = msg_id(msg_id((NuiId)g_mac_timer_cls, "alloc"), "init");
    *(NuiWindow **)((char *)tgt + g_mac_iv_tmr) = win;
    NuiId tmr = ((NuiId (*)(NuiId, NuiSel, double, NuiId, NuiSel, NuiId, NuiBool))g_mac.objc_msgSend_fn)(
        MCLS("NSTimer"), MSEL("timerWithTimeInterval:target:selector:userInfo:repeats:"),
        1.0 / 60.0, tgt, MSEL("animTick:"), NULL, 1
    );
    NuiId rl = msg_id(MCLS("NSRunLoop"), "mainRunLoop");
    if (rl && g_mac.kNSRunLoopCommonModes && *g_mac.kNSRunLoopCommonModes) {
        msg_void_id_id(rl, "addTimer:forMode:", tmr, *g_mac.kNSRunLoopCommonModes);
    }
    win->plat_aux = tmr;
}

static void nui_plat_win_close(NuiWindow *win) {
    if (win && win->plat_win && g_mac.ok) msg_void((NuiId)win->plat_win, "close");
}

static void nui_plat_win_sync_natives(NuiWindow *win) {
    if (win && win->root && win->plat_view) {
        nui_mac_sync_appearance(win);
        nui_mac_sync_natives_rec(win, win->root);
        /* Keep GraceOverlayView on top of any newly added WKWebView/NSTextField subviews! */
        NuiId subs = msg_id((NuiId)win->plat_view, "subviews");
        int64_t cnt = subs ? msg_i64(subs, "count") : 0;
        for (int64_t i = 0; i < cnt - 1; i++) {
            NuiId v = ((NuiId (*)(NuiId, NuiSel, int64_t))g_mac.objc_msgSend_fn)(subs, MSEL("objectAtIndex:"), i);
            if (v && msg_id(v, "class") == (NuiId)g_mac_overlay_view_cls) {
                msg_id(v, "retain");
                msg_void(v, "removeFromSuperview");
                msg_void_id((NuiId)win->plat_view, "addSubview:", v);
                NuiId ov_layer = msg_id(v, "layer");
                if (ov_layer) msg_void_f64(ov_layer, "setZPosition:", 1000.0);
                msg_void(v, "release");
                break;
            }
        }
    }
}

static void nui_plat_destroy_native(NuiWindow *win, NuiElem *el) {
    (void)win;
    if (el && el->native_widget && g_mac.ok) {
        msg_void((NuiId)el->native_widget, "removeFromSuperview");
    }
}

static void nui_plat_measure_text(NuiWindow *win, const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h) {
    (void)win;
    if (!nui_mac_load_libs()) return;
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId astr = nui_mac_make_attr_str(text ? text : "", font_size, weight, mono, nui_rgba_f(1, 1, 1, 1), NUI_TEXT_LEFT, 0);
    NuiCGSize lim = { max_w > 0.0 ? max_w : 100000.0, 100000.0 };
    NuiCGRect br;
#if defined(__x86_64__)
    ((void (*)(NuiCGRect *, NuiId, NuiSel, NuiCGSize, int64_t, NuiId))g_mac.objc_msgSend_stret_fn)(
        &br, astr, MSEL("boundingRectWithSize:options:context:"), lim, 1 | 2, NULL
    );
#else
    br = ((NuiCGRect (*)(NuiId, NuiSel, NuiCGSize, int64_t, NuiId))g_mac.objc_msgSend_fn)(
        astr, MSEL("boundingRectWithSize:options:context:"), lim, 1 | 2, NULL
    );
#endif
    msg_void(astr, "release");
    g_mac.objc_autoreleasePoolPop(pool);
    if (out_w) *out_w = ceil(br.size.width) + 2.0;
    if (out_h) *out_h = ceil(br.size.height) + 1.0;
}

static void nui_plat_webview_cmd(NuiWindow *win, NuiElem *el, int cmd, const char *a, const char *b) {
    (void)win;
    if (!el || !el->native_widget || !g_mac.webkit_ok) return;
    NuiId wv = (NuiId)el->native_widget;
    if (cmd == NUI_WV_LOAD_URL) {
        NuiId u = msg_id_id(MCLS("NSURL"), "URLWithString:", nui_nsstr(a));
        if (u) msg_id_id(wv, "loadRequest:", msg_id_id(MCLS("NSURLRequest"), "requestWithURL:", u));
    } else if (cmd == NUI_WV_LOAD_HTML) {
        NuiId base = msg_id_id(MCLS("NSURL"), "URLWithString:", nui_nsstr(b && b[0] ? b : "https://grace.local/"));
        msg_id_id_id(wv, "loadHTMLString:baseURL:", nui_nsstr(a), base);
    } else if (cmd == NUI_WV_EVAL_JS) {
        msg_void_id_id(wv, "evaluateJavaScript:completionHandler:", nui_nsstr(a), NULL);
    } else if (cmd == NUI_WV_GO_BACK) {
        msg_id(wv, "goBack");
    } else if (cmd == NUI_WV_GO_FORWARD) {
        msg_id(wv, "goForward");
    } else if (cmd == NUI_WV_RELOAD) {
        msg_id(wv, "reload");
    }
}

static char *nui_plat_file_dialog(NuiWindow *win, int save_mode, const char *title, const char *arg) {
    (void)win;
    if (!nui_mac_load_libs()) return nui_strdup("");
    void *pool = g_mac.objc_autoreleasePoolPush();
    NuiId panel = save_mode ? msg_id(MCLS("NSSavePanel"), "savePanel") : msg_id(MCLS("NSOpenPanel"), "openPanel");
    if (!panel) { g_mac.objc_autoreleasePoolPop(pool); return nui_strdup(""); }
    msg_void_id(panel, "setTitle:", nui_nsstr(title));
    if (save_mode && arg && arg[0]) msg_void_id(panel, "setNameFieldStringValue:", nui_nsstr(arg));
    int64_t resp = msg_i64(panel, "runModal");
    char *out = nui_strdup("");
    if (resp == 1) { /* NSModalResponseOK */
        NuiId u = msg_id(panel, "URL");
        NuiId p = u ? msg_id(u, "path") : NULL;
        const char *cs = p ? msg_cstr(p, "UTF8String") : "";
        free(out);
        out = nui_strdup(cs);
    }
    g_mac.objc_autoreleasePoolPop(pool);
    return out;
}

/* Pure-C Objective-C Block ABI for WKWebView takeSnapshotWithConfiguration:completionHandler: */
typedef struct NuiMacBlockDesc {
    unsigned long reserved;
    unsigned long size;
} NuiMacBlockDesc;

typedef struct NuiMacWkSnapState {
    int done;
    int cancelled;
    NuiId img;
} NuiMacWkSnapState;

typedef struct NuiMacWkSnapBlock {
    void *isa;
    int flags;
    int reserved;
    void (*invoke)(struct NuiMacWkSnapBlock *, NuiId img, NuiId err);
    NuiMacBlockDesc *descriptor;
    NuiMacWkSnapState *state;
} NuiMacWkSnapBlock;

static NuiMacBlockDesc g_mac_wk_snap_desc = { 0, sizeof(NuiMacWkSnapBlock) };

static void nui_mac_wk_snap_invoke(NuiMacWkSnapBlock *blk, NuiId img, NuiId err) {
    (void)err;
    NuiMacWkSnapState *st = blk ? blk->state : NULL;
    if (!st) return;
    if (st->cancelled) {
        free(st);
        return;
    }
    if (img) st->img = msg_id(img, "retain");
    st->done = 1;
}

static NuiId nui_mac_capture_wkwebview(NuiId wv) {
    if (!wv || !g_mac.block_stack_isa) return NULL;
    NuiMacWkSnapState *st = (NuiMacWkSnapState *)calloc(1, sizeof(NuiMacWkSnapState));
    if (!st) return NULL;
    NuiMacWkSnapBlock blk;
    blk.isa = g_mac.block_stack_isa;
    blk.flags = 0;
    blk.reserved = 0;
    blk.invoke = nui_mac_wk_snap_invoke;
    blk.descriptor = &g_mac_wk_snap_desc;
    blk.state = st;
    msg_void_id_id(wv, "takeSnapshotWithConfiguration:completionHandler:", NULL, (NuiId)&blk);
    NuiId rl = msg_id(MCLS("NSRunLoop"), "currentRunLoop");
    NuiId mode = (g_mac.kNSDefaultRunLoopMode && *g_mac.kNSDefaultRunLoopMode)
                     ? *g_mac.kNSDefaultRunLoopMode : nui_nsstr("kCFRunLoopDefaultMode");
    for (int iter = 0; iter < 150 && !st->done; iter++) {
        NuiId until = ((NuiId (*)(NuiId, NuiSel, double))g_mac.objc_msgSend_fn)(
            MCLS("NSDate"), MSEL("dateWithTimeIntervalSinceNow:"), 0.01
        );
        ((NuiBool (*)(NuiId, NuiSel, NuiId, NuiId))g_mac.objc_msgSend_fn)(
            rl, MSEL("runMode:beforeDate:"), mode, until
        );
    }
    if (st->done) {
        NuiId img = st->img;
        free(st);
        return img;
    }
    st->cancelled = 1;
    return NULL;
}

static void nui_mac_composite_webviews_rec(NuiElem *el, void *cg, int *did_any) {
    if (!el || el->style.display == NUI_DISPLAY_NONE) return;
    if (el->kind == NUI_KIND_WEBVIEW && el->native_widget && el->w > 1.0 && el->h > 1.0) {
        NuiId img = nui_mac_capture_wkwebview((NuiId)el->native_widget);
        if (img) {
            double it = el->parent ? el->parent->style.border_w[0] : 0.0;
            double ir = el->parent ? el->parent->style.border_w[1] : 0.0;
            double ib = el->parent ? el->parent->style.border_w[2] : 0.0;
            double il = el->parent ? el->parent->style.border_w[3] : 0.0;
            double wx = el->abs_x + il, wy = el->abs_y + it;
            double ww = nui_fmaxd(1.0, el->w - il - ir), wh = nui_fmaxd(1.0, el->h - it - ib);
            double rad = el->style.radius_full ? nui_fmind(ww, wh) * 0.5 : nui_fmaxd(0.0, el->style.radius - il);
            g_mac.CGContextSaveGState(cg);
            if (rad > 0.1) {
                g_mac.CGContextBeginPath(cg);
                nui_cg_add_rrect(cg, wx, wy, ww, wh, rad);
                g_mac.CGContextClip(cg);
            }
            NuiCGRect dst = { { wx, wy }, { ww, wh } };
            NuiCGRect zero = { { 0, 0 }, { 0, 0 } };
            ((void (*)(NuiId, NuiSel, NuiCGRect, NuiCGRect, int64_t, NuiCGFloat, NuiBool, NuiId))g_mac.objc_msgSend_fn)(
                img, MSEL("drawInRect:fromRect:operation:fraction:respectFlipped:hints:"),
                dst, zero, 2 /* SourceOver */, 1.0, 1, NULL
            );
            g_mac.CGContextRestoreGState(cg);
            msg_void(img, "release");
            if (did_any) *did_any = 1;
        }
    }
    for (int i = 0; i < el->child_len; i++) {
        nui_mac_composite_webviews_rec(el->children[i], cg, did_any);
    }
}

static int nui_plat_win_screenshot(NuiWindow *win, const char *path) {
    if (!win || !win->plat_view || !g_mac.ok) return 0;
    void *pool = g_mac.objc_autoreleasePoolPush();
    nui_win_prepare_frame(win);
    NuiId view = (NuiId)win->plat_view;
    msg_void(view, "displayIfNeeded");
    NuiCGRect b = msg_rect(view, "bounds");
    NuiId rep = msg_id_rect(view, "bitmapImageRepForCachingDisplayInRect:", b);
    if (!rep) { g_mac.objc_autoreleasePoolPop(pool); return 0; }
    ((void (*)(NuiId, NuiSel, NuiCGRect, NuiId))g_mac.objc_msgSend_fn)(
        view, MSEL("cacheDisplayInRect:toBitmapImageRep:"), b, rep
    );

    /* Composite live GPU WKWebView snapshots + z_index > 0 overlays cleanly into rep */
    NuiId gctx = msg_id_id(MCLS("NSGraphicsContext"), "graphicsContextWithBitmapImageRep:", rep);
    if (gctx && win->root) {
        void *cg = (void *)msg_id(gctx, "CGContext");
        if (cg) {
            NuiId prev = msg_id(MCLS("NSGraphicsContext"), "currentContext");
            /* Flip CGContext AND wrap in a flipped NSGraphicsContext so NSImage & NSAttributedString draw upright! */
            g_mac.CGContextSaveGState(cg);
            g_mac.CGContextTranslateCTM(cg, 0.0, b.size.height);
            g_mac.CGContextScaleCTM(cg, 1.0, -1.0);
            NuiId fctx = ((NuiId (*)(NuiId, NuiSel, void *, NuiBool))g_mac.objc_msgSend_fn)(
                MCLS("NSGraphicsContext"), MSEL("graphicsContextWithCGContext:flipped:"), cg, 1
            );
            msg_void_id(MCLS("NSGraphicsContext"), "setCurrentContext:", fctx ? fctx : gctx);
            int did_wv = 0;
            nui_mac_composite_webviews_rec(win->root, cg, &did_wv);
            if (did_wv) {
                void *cs = g_mac.CGColorSpaceCreateDeviceRGB();
                nui_mac_paint_elem(win, win->root, cg, cs, 1);
                g_mac.CGColorSpaceRelease(cs);
            }
            msg_void_id(MCLS("NSGraphicsContext"), "setCurrentContext:", prev);
            g_mac.CGContextRestoreGState(cg);
        }
    }

    /* NSBitmapImageFileTypePNG = 4 */
    NuiId png = ((NuiId (*)(NuiId, NuiSel, uint64_t, NuiId))g_mac.objc_msgSend_fn)(
        rep, MSEL("representationUsingType:properties:"), 4ULL, msg_id(MCLS("NSDictionary"), "dictionary")
    );
    NuiBool ok = 0;
    if (png) {
        ok = ((NuiBool (*)(NuiId, NuiSel, NuiId, NuiBool))g_mac.objc_msgSend_fn)(
            png, MSEL("writeToFile:atomically:"), nui_nsstr(path), 1
        );
    }
    g_mac.objc_autoreleasePoolPop(pool);
    return ok ? 1 : 0;
}

static void nui_plat_schedule_timer(NuiApp *app, NuiTimer *t) {
    (void)app;
    if (!t || !g_mac.ok) return;
    NuiId tgt = msg_id(msg_id((NuiId)g_mac_timer_cls, "alloc"), "init");
    *(NuiTimer **)((char *)tgt + g_mac_iv_tmr) = t;
    NuiId tmr = ((NuiId (*)(NuiId, NuiSel, double, NuiId, NuiSel, NuiId, NuiBool))g_mac.objc_msgSend_fn)(
        MCLS("NSTimer"), MSEL("timerWithTimeInterval:target:selector:userInfo:repeats:"),
        (double)t->interval_ms / 1000.0, tgt, MSEL("userTick:"), NULL, t->repeating ? 1 : 0
    );
    NuiId rl = msg_id(MCLS("NSRunLoop"), "mainRunLoop");
    if (rl && g_mac.kNSRunLoopCommonModes && *g_mac.kNSRunLoopCommonModes) {
        msg_void_id_id(rl, "addTimer:forMode:", tmr, *g_mac.kNSRunLoopCommonModes);
    }
    t->plat_handle = tmr;
}

static void nui_plat_cancel_timer(NuiApp *app, NuiTimer *t) {
    (void)app;
    if (t && t->plat_handle && g_mac.ok) {
        msg_void((NuiId)t->plat_handle, "invalidate");
        t->plat_handle = NULL;
    }
}

#endif /* __APPLE__ */
