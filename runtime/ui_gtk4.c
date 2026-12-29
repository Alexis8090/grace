/* ==========================================================================
 * runtime/ui_gtk4.c — Linux GDK 4 / GTK 4 + GSK + Pango/Cairo + Lazy WebKitGTK 6.0
 *
 * Pure-C zero-header `dlopen` backend:
 *   - ZERO compile-time GTK/WebKit headers or `-lgtk-4` linker flags required
 *   - Works across GTK 4.6 through 4.24+ (Wayland & X11, fractional HiDPI)
 *   - Custom `GraceRootView` (`GtkWidget` subclass) painting via GPU-accelerated GSK
 *     (`GskRenderNode`: rounded clips, gradients, outset shadows, borders, Pango GPU text)
 *   - Real hosted native `GtkEntry`, `GtkPasswordEntry`, `GtkTextView`, and lazy `WebKitWebView`
 *     with GSK rounded clipping and zero-airspace Grace overlays on top
 *   - `GdkFrameClock` vsync animations, `GdkClipboard`, XDG Portal file dialogs, PNG screenshots
 * ========================================================================== */

#ifdef __linux__

/* ---------- Minimal GTK 4 / GDK 4 / GSK / Pango / Cairo ABI Structs ---------- */

typedef size_t   NuiGType;
typedef int      NuiGBool;
typedef uint32_t NuiGUint;
typedef int32_t  NuiGInt;

typedef struct NuiGTypeQuery {
    NuiGType type;
    const char *type_name;
    NuiGUint class_size;
    NuiGUint instance_size;
} NuiGTypeQuery;

typedef struct NuiGdkRGBA {
    float red;
    float green;
    float blue;
    float alpha;
} NuiGdkRGBA;

typedef struct NuiGskPoint {
    float x;
    float y;
} NuiGskPoint;

typedef struct NuiGskSize {
    float width;
    float height;
} NuiGskSize;

typedef struct NuiGskRect {
    NuiGskPoint origin;
    NuiGskSize size;
} NuiGskRect;

typedef struct NuiGskRoundedRect {
    NuiGskRect bounds;
    NuiGskSize corner[4];
} NuiGskRoundedRect;

typedef struct NuiGskColorStop {
    float offset;
    NuiGdkRGBA color;
} NuiGskColorStop;

/* GTK 4 ABI-guaranteed GtkWidgetClass vtable offsets (verified on GTK 4.x x86_64/aarch64) */
#define NUI_GTK_OFF_SIZE_ALLOCATE 200
#define NUI_GTK_OFF_MEASURE       232
#define NUI_GTK_OFF_SNAPSHOT      320

#define NUI_PANGO_SCALE           1024
#define NUI_PANGO_WRAP_WORD_CHAR  2
#define NUI_PANGO_ELLIPSIZE_END   3
#define NUI_GDK_SHIFT_MASK        1
#define NUI_GDK_CONTROL_MASK      4
#define NUI_GDK_ALT_MASK          8
#define NUI_GDK_SUPER_MASK        67108864

/* ---------- Dynamic Symbol Table (`dlopen`) ---------- */

typedef struct NuiGtkSyms {
    int loaded;
    int ok;
    void *h_gtk;
    void *h_gobj;
    void *h_glib;
    void *h_pango;
    void *h_pcairo;
    void *h_cairo;
    void *h_webkit;
    int webkit_checked;
    int webkit_ok;

    /* GLib / GObject */
    void (*g_object_unref)(void *);
    void *(*g_object_ref)(void *);
    void *(*g_object_new)(NuiGType, const char *, ...);
    void (*g_object_set_data)(void *, const char *, void *);
    void *(*g_object_get_data)(void *, const char *);
    void (*g_object_get)(void *, const char *, ...);
    unsigned long (*g_signal_connect_data)(void *, const char *, void *, void *, void *, int);
    void (*g_type_query)(NuiGType, NuiGTypeQuery *);
    NuiGType (*g_type_register_static_simple)(NuiGType, const char *, NuiGUint, void (*)(void *, void *), NuiGUint, void (*)(void *, void *), int);
    NuiGUint (*g_timeout_add)(NuiGUint, NuiGBool (*)(void *), void *);
    NuiGBool (*g_source_remove)(NuiGUint);
    void *(*g_main_context_default)(void);
    NuiGBool (*g_main_context_iteration)(void *, NuiGBool);
    void (*g_free)(void *);
    char *(*g_file_get_path)(void *);
    int (*g_application_run)(void *, int, char **);
    void (*g_application_quit)(void *);

    /* GTK 4 Core & Window */
    NuiGBool (*gtk_init_check)(void);
    void *(*gtk_application_new)(const char *, int);
    void *(*gtk_application_window_new)(void *);
    void (*gtk_window_set_title)(void *, const char *);
    void (*gtk_window_set_default_size)(void *, int, int);
    void (*gtk_window_set_resizable)(void *, NuiGBool);
    void (*gtk_window_set_decorated)(void *, NuiGBool);
    void (*gtk_window_set_child)(void *, void *);
    void (*gtk_window_present)(void *);
    void (*gtk_window_close)(void *);
    void *(*gtk_settings_get_default)(void);
    void *(*gtk_css_provider_new)(void);
    void (*gtk_css_provider_load_from_string)(void *, const char *);
    void (*gtk_css_provider_load_from_data)(void *, const char *, ssize_t);
    void (*gtk_style_context_add_provider_for_display)(void *, void *, NuiGUint);

    /* GtkWidget */
    NuiGType (*gtk_widget_get_type)(void);
    void (*gtk_widget_set_parent)(void *, void *);
    void (*gtk_widget_unparent)(void *);
    void (*gtk_widget_set_visible)(void *, NuiGBool);
    void (*gtk_widget_queue_draw)(void *);
    void (*gtk_widget_queue_allocate)(void *);
    void (*gtk_widget_set_size_request)(void *, int, int);
    int (*gtk_widget_get_width)(void *);
    int (*gtk_widget_get_height)(void *);
    int (*gtk_widget_get_scale_factor)(void *);
    void (*gtk_widget_allocate)(void *, int, int, int, void *);
    void (*gtk_widget_measure)(void *, int, int, int *, int *, int *, int *);
    void (*gtk_widget_snapshot_child)(void *, void *, void *);
    void (*gtk_widget_add_controller)(void *, void *);
    void (*gtk_widget_set_focusable)(void *, NuiGBool);
    NuiGBool (*gtk_widget_grab_focus)(void *);
    void (*gtk_widget_set_cursor_from_name)(void *, const char *);
    void *(*gtk_widget_create_pango_layout)(void *, const char *);
    void *(*gtk_widget_get_native)(void *);
    void (*gtk_widget_add_css_class)(void *, const char *);
    void (*gtk_widget_remove_css_class)(void *, const char *);
    NuiGUint (*gtk_widget_add_tick_callback)(void *, NuiGBool (*)(void *, void *, void *), void *, void *);
    void (*gtk_widget_remove_tick_callback)(void *, NuiGUint);

    /* GSK / Snapshot / Paintable / Texture */
    void *(*gtk_snapshot_new)(void);
    void *(*gtk_snapshot_free_to_node)(void *);
    void (*gtk_snapshot_save)(void *);
    void (*gtk_snapshot_restore)(void *);
    void (*gtk_snapshot_translate)(void *, const NuiGskPoint *);
    void (*gtk_snapshot_scale)(void *, float, float);
    void (*gtk_snapshot_rotate)(void *, float);
    void (*gtk_snapshot_push_opacity)(void *, double);
    void (*gtk_snapshot_push_clip)(void *, const NuiGskRect *);
    void (*gtk_snapshot_push_rounded_clip)(void *, const NuiGskRoundedRect *);
    void (*gtk_snapshot_pop)(void *);
    void (*gtk_snapshot_append_color)(void *, const NuiGdkRGBA *, const NuiGskRect *);
    void (*gtk_snapshot_append_linear_gradient)(void *, const NuiGskRect *, const NuiGskPoint *, const NuiGskPoint *, const NuiGskColorStop *, size_t);
    void (*gtk_snapshot_append_border)(void *, const NuiGskRoundedRect *, const float[4], const NuiGdkRGBA[4]);
    void (*gtk_snapshot_append_outset_shadow)(void *, const NuiGskRoundedRect *, const NuiGdkRGBA *, float, float, float, float);
    void (*gtk_snapshot_append_layout)(void *, void *, const NuiGdkRGBA *);
    void (*gtk_snapshot_append_texture)(void *, void *, const NuiGskRect *);
    void *(*gtk_snapshot_append_cairo)(void *, const NuiGskRect *);
    void *(*gsk_transform_translate)(void *, const NuiGskPoint *);
    void (*gsk_render_node_unref)(void *);
    void *(*gtk_native_get_renderer)(void *);
    void *(*gsk_renderer_render_texture)(void *, void *, const NuiGskRect *);
    void *(*gtk_widget_paintable_new)(void *);
    void (*gdk_paintable_snapshot)(void *, void *, double, double);
    void *(*gdk_texture_new_from_filename)(const char *, void **);
    NuiGBool (*gdk_texture_save_to_png)(void *, const char *);
    void *(*gdk_display_get_default)(void);
    void *(*gdk_display_get_clipboard)(void *);
    void (*gdk_clipboard_set_text)(void *, const char *);
    void (*gdk_clipboard_read_text_async)(void *, void *, void (*)(void *, void *, void *), void *);
    char *(*gdk_clipboard_read_text_finish)(void *, void *, void **);
    int64_t (*gdk_frame_clock_get_frame_time)(void *);
    const char *(*gdk_keyval_name)(NuiGUint);

    /* Event Controllers */
    void *(*gtk_event_controller_motion_new)(void);
    void *(*gtk_gesture_click_new)(void);
    void *(*gtk_event_controller_scroll_new)(int);
    void *(*gtk_event_controller_key_new)(void);

    /* Native Hosted Controls */
    void *(*gtk_entry_new)(void);
    void (*gtk_entry_set_placeholder_text)(void *, const char *);
    void (*gtk_entry_set_visibility)(void *, NuiGBool);
    void (*gtk_editable_set_text)(void *, const char *);
    const char *(*gtk_editable_get_text)(void *);
    void *(*gtk_scrolled_window_new)(void);
    void (*gtk_scrolled_window_set_child)(void *, void *);
    void *(*gtk_text_view_new)(void);
    void (*gtk_text_view_set_wrap_mode)(void *, int);
    void *(*gtk_text_view_get_buffer)(void *);
    void (*gtk_text_buffer_set_text)(void *, const char *, int);
    void (*gtk_text_buffer_get_bounds)(void *, char[80], char[80]);
    char *(*gtk_text_buffer_get_text)(void *, const char[80], const char[80], NuiGBool);

    /* File Dialog (GTK 4.10+) */
    void *(*gtk_file_dialog_new)(void);
    void (*gtk_file_dialog_set_title)(void *, const char *);
    void (*gtk_file_dialog_set_initial_name)(void *, const char *);
    void (*gtk_file_dialog_open)(void *, void *, void *, void (*)(void *, void *, void *), void *);
    void *(*gtk_file_dialog_open_finish)(void *, void *, void **);
    void (*gtk_file_dialog_save)(void *, void *, void *, void (*)(void *, void *, void *), void *);
    void *(*gtk_file_dialog_save_finish)(void *, void *, void **);

    /* Pango & PangoCairo */
    void *(*pango_font_description_new)(void);
    void (*pango_font_description_free)(void *);
    void (*pango_font_description_set_family)(void *, const char *);
    void (*pango_font_description_set_weight)(void *, int);
    void (*pango_font_description_set_absolute_size)(void *, double);
    void (*pango_layout_set_font_description)(void *, const void *);
    void (*pango_layout_set_text)(void *, const char *, int);
    void (*pango_layout_set_width)(void *, int);
    void (*pango_layout_set_wrap)(void *, int);
    void (*pango_layout_set_ellipsize)(void *, int);
    void (*pango_layout_set_alignment)(void *, int);
    void (*pango_layout_get_pixel_size)(void *, int *, int *);
    void *(*pango_cairo_create_layout)(void *);
    void (*pango_cairo_show_layout)(void *, void *);

    /* Cairo */
    void (*cairo_destroy)(void *);
    void (*cairo_save)(void *);
    void (*cairo_restore)(void *);
    void (*cairo_translate)(void *, double, double);
    void (*cairo_scale)(void *, double, double);
    void (*cairo_rotate)(void *, double);
    void (*cairo_set_source_rgba)(void *, double, double, double, double);
    void (*cairo_set_line_width)(void *, double);
    void (*cairo_rectangle)(void *, double, double, double, double);
    void (*cairo_new_path)(void *);
    void (*cairo_new_sub_path)(void *);
    void (*cairo_move_to)(void *, double, double);
    void (*cairo_line_to)(void *, double, double);
    void (*cairo_arc)(void *, double, double, double, double, double);
    void (*cairo_close_path)(void *);
    void (*cairo_fill)(void *);
    void (*cairo_stroke)(void *);
    void (*cairo_paint)(void *);
    void *(*cairo_pattern_create_linear)(double, double, double, double);
    void (*cairo_pattern_add_color_stop_rgba)(void *, double, double, double, double, double);
    void (*cairo_set_source)(void *, void *);
    void (*cairo_pattern_destroy)(void *);

    /* Lazy WebKitGTK 6.0 */
    void *(*webkit_web_view_new)(void);
    void (*webkit_web_view_load_uri)(void *, const char *);
    void (*webkit_web_view_load_html)(void *, const char *, const char *);
    void (*webkit_web_view_evaluate_javascript)(void *, const char *, ssize_t, const char *, const char *, void *, void *, void *);
    void (*webkit_web_view_go_back)(void *);
    void (*webkit_web_view_go_forward)(void *);
    void (*webkit_web_view_reload)(void *);
    void *(*webkit_web_view_get_user_content_manager)(void *);
    NuiGBool (*webkit_user_content_manager_register_script_message_handler)(void *, const char *, const char *);
    void (*webkit_user_content_manager_add_script)(void *, void *);
    void *(*webkit_user_script_new)(const char *, int, int, const char *const *, const char *const *);
    void (*webkit_user_script_unref)(void *);
    char *(*jsc_value_to_string)(void *);
} NuiGtkSyms;

static NuiGtkSyms g_gtk;
static NuiGType g_grace_root_gtype = 0;

/* Simple image texture cache (path -> GdkTexture*) */
typedef struct NuiGtkTexEntry {
    char *path;
    void *texture;
} NuiGtkTexEntry;
static NuiGtkTexEntry *g_gtk_tex_cache = NULL;
static int g_gtk_tex_len = 0;
static int g_gtk_tex_cap = 0;

static void *nui_gtk_get_texture(const char *path) {
    if (!path || !path[0] || !g_gtk.gdk_texture_new_from_filename) return NULL;
    for (int i = 0; i < g_gtk_tex_len; i++) {
        if (strcmp(g_gtk_tex_cache[i].path, path) == 0) return g_gtk_tex_cache[i].texture;
    }
    void *tex = g_gtk.gdk_texture_new_from_filename(path, NULL);
    if (!tex) return NULL;
    if (g_gtk_tex_len >= g_gtk_tex_cap) {
        g_gtk_tex_cap = g_gtk_tex_cap ? g_gtk_tex_cap * 2 : 16;
        g_gtk_tex_cache = (NuiGtkTexEntry *)realloc(g_gtk_tex_cache, (size_t)g_gtk_tex_cap * sizeof(NuiGtkTexEntry));
    }
    g_gtk_tex_cache[g_gtk_tex_len].path = nui_strdup(path);
    g_gtk_tex_cache[g_gtk_tex_len].texture = tex;
    g_gtk_tex_len++;
    return tex;
}

#define NUI_LOAD_SYM(handle, field) do { *(void **)(&g_gtk.field) = dlsym((handle), #field); } while (0)

static int nui_gtk_load_libs(void) {
    if (g_gtk.loaded) return g_gtk.ok;
    g_gtk.loaded = 1;
    g_gtk.h_gtk = dlopen("libgtk-4.so.1", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_gtk.h_gtk) g_gtk.h_gtk = dlopen("libgtk-4.so", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_gtk.h_gtk) return 0;

    g_gtk.h_gobj = dlopen("libgobject-2.0.so.0", RTLD_LAZY | RTLD_GLOBAL);
    g_gtk.h_glib = dlopen("libglib-2.0.so.0", RTLD_LAZY | RTLD_GLOBAL);
    g_gtk.h_pango = dlopen("libpango-1.0.so.0", RTLD_LAZY | RTLD_GLOBAL);
    g_gtk.h_pcairo = dlopen("libpangocairo-1.0.so.0", RTLD_LAZY | RTLD_GLOBAL);
    g_gtk.h_cairo = dlopen("libcairo.so.2", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_gtk.h_gobj) g_gtk.h_gobj = g_gtk.h_gtk;
    if (!g_gtk.h_glib) g_gtk.h_glib = g_gtk.h_gtk;
    if (!g_gtk.h_pango) g_gtk.h_pango = g_gtk.h_gtk;
    if (!g_gtk.h_pcairo) g_gtk.h_pcairo = g_gtk.h_gtk;
    if (!g_gtk.h_cairo) g_gtk.h_cairo = g_gtk.h_gtk;

    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_unref);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_ref);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_new);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_set_data);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_get_data);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_object_get);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_signal_connect_data);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_type_query);
    NUI_LOAD_SYM(g_gtk.h_gobj, g_type_register_static_simple);
    NUI_LOAD_SYM(g_gtk.h_glib, g_timeout_add);
    NUI_LOAD_SYM(g_gtk.h_glib, g_source_remove);
    NUI_LOAD_SYM(g_gtk.h_glib, g_main_context_default);
    NUI_LOAD_SYM(g_gtk.h_glib, g_main_context_iteration);
    NUI_LOAD_SYM(g_gtk.h_glib, g_free);
    NUI_LOAD_SYM(g_gtk.h_gtk, g_file_get_path);
    NUI_LOAD_SYM(g_gtk.h_gtk, g_application_run);
    NUI_LOAD_SYM(g_gtk.h_gtk, g_application_quit);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_init_check);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_application_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_application_window_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_set_title);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_set_default_size);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_set_resizable);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_set_decorated);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_set_child);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_present);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_window_close);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_settings_get_default);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_css_provider_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_css_provider_load_from_string);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_css_provider_load_from_data);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_style_context_add_provider_for_display);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_get_type);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_set_parent);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_unparent);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_set_visible);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_queue_draw);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_queue_allocate);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_set_size_request);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_get_width);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_get_height);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_get_scale_factor);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_allocate);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_measure);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_snapshot_child);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_add_controller);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_set_focusable);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_grab_focus);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_set_cursor_from_name);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_create_pango_layout);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_get_native);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_add_css_class);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_remove_css_class);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_add_tick_callback);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_remove_tick_callback);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_free_to_node);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_save);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_restore);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_translate);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_scale);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_rotate);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_push_opacity);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_push_clip);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_push_rounded_clip);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_pop);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_color);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_linear_gradient);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_border);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_outset_shadow);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_layout);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_texture);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_snapshot_append_cairo);
    NUI_LOAD_SYM(g_gtk.h_gtk, gsk_transform_translate);
    NUI_LOAD_SYM(g_gtk.h_gtk, gsk_render_node_unref);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_native_get_renderer);
    NUI_LOAD_SYM(g_gtk.h_gtk, gsk_renderer_render_texture);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_widget_paintable_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_paintable_snapshot);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_texture_new_from_filename);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_texture_save_to_png);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_display_get_default);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_display_get_clipboard);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_clipboard_set_text);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_clipboard_read_text_async);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_clipboard_read_text_finish);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_frame_clock_get_frame_time);
    NUI_LOAD_SYM(g_gtk.h_gtk, gdk_keyval_name);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_event_controller_motion_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_gesture_click_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_event_controller_scroll_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_event_controller_key_new);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_entry_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_entry_set_placeholder_text);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_entry_set_visibility);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_editable_set_text);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_editable_get_text);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_scrolled_window_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_scrolled_window_set_child);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_view_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_view_set_wrap_mode);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_view_get_buffer);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_buffer_set_text);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_buffer_get_bounds);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_text_buffer_get_text);

    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_new);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_set_title);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_set_initial_name);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_open);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_open_finish);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_save);
    NUI_LOAD_SYM(g_gtk.h_gtk, gtk_file_dialog_save_finish);

    NUI_LOAD_SYM(g_gtk.h_pango, pango_font_description_new);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_font_description_free);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_font_description_set_family);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_font_description_set_weight);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_font_description_set_absolute_size);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_font_description);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_text);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_width);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_wrap);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_ellipsize);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_set_alignment);
    NUI_LOAD_SYM(g_gtk.h_pango, pango_layout_get_pixel_size);
    NUI_LOAD_SYM(g_gtk.h_pcairo, pango_cairo_create_layout);
    NUI_LOAD_SYM(g_gtk.h_pcairo, pango_cairo_show_layout);

    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_destroy);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_save);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_restore);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_translate);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_scale);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_rotate);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_set_source_rgba);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_set_line_width);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_rectangle);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_new_path);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_new_sub_path);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_move_to);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_line_to);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_arc);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_close_path);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_fill);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_stroke);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_paint);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_pattern_create_linear);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_pattern_add_color_stop_rgba);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_set_source);
    NUI_LOAD_SYM(g_gtk.h_cairo, cairo_pattern_destroy);

    g_gtk.ok = (g_gtk.gtk_application_new && g_gtk.gtk_widget_get_type &&
                g_gtk.g_type_register_static_simple && g_gtk.gtk_snapshot_append_color) ? 1 : 0;
    return g_gtk.ok;
}

static int nui_gtk_load_webkit(void) {
    if (g_gtk.webkit_checked) return g_gtk.webkit_ok;
    g_gtk.webkit_checked = 1;
    g_gtk.h_webkit = dlopen("libwebkitgtk-6.0.so.4", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_gtk.h_webkit) g_gtk.h_webkit = dlopen("libwebkitgtk-6.0.so", RTLD_LAZY | RTLD_GLOBAL);
    if (!g_gtk.h_webkit) return 0;

    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_new);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_load_uri);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_load_html);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_evaluate_javascript);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_go_back);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_go_forward);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_reload);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_web_view_get_user_content_manager);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_user_content_manager_register_script_message_handler);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_user_content_manager_add_script);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_user_script_new);
    NUI_LOAD_SYM(g_gtk.h_webkit, webkit_user_script_unref);
    NUI_LOAD_SYM(g_gtk.h_webkit, jsc_value_to_string);

    g_gtk.webkit_ok = (g_gtk.webkit_web_view_new != NULL) ? 1 : 0;
    return g_gtk.webkit_ok;
}

/* ---------- Helper: GSK Rounded Rect & Cairo Path ---------- */

static void nui_gsk_rrect_init(NuiGskRoundedRect *rr, float x, float y, float w, float h, float r) {
    float max_r = (w < h ? w : h) * 0.5f;
    if (r < 0.0f) r = 0.0f;
    if (r > max_r) r = max_r;
    rr->bounds.origin.x = x;
    rr->bounds.origin.y = y;
    rr->bounds.size.width = w;
    rr->bounds.size.height = h;
    for (int i = 0; i < 4; i++) {
        rr->corner[i].width = r;
        rr->corner[i].height = r;
    }
}

static void nui_cairo_rrect_path(void *cr, double x, double y, double w, double h, double r) {
    double max_r = nui_fmind(w, h) * 0.5;
    if (r < 0.0) r = 0.0;
    if (r > max_r) r = max_r;
    const double pi = 3.14159265358979323846;
    g_gtk.cairo_new_sub_path(cr);
    if (r <= 0.1) {
        g_gtk.cairo_rectangle(cr, x, y, w, h);
        return;
    }
    g_gtk.cairo_arc(cr, x + w - r, y + r,     r, -pi * 0.5, 0.0);
    g_gtk.cairo_arc(cr, x + w - r, y + h - r, r, 0.0,       pi * 0.5);
    g_gtk.cairo_arc(cr, x + r,     y + h - r, r, pi * 0.5,  pi);
    g_gtk.cairo_arc(cr, x + r,     y + r,     r, pi,        pi * 1.5);
    g_gtk.cairo_close_path(cr);
}

static void *nui_gtk_make_pango_layout(void *widget, const char *text, double font_size, int weight, int mono, double max_w, int align, int truncate) {
    if (!widget || !g_gtk.gtk_widget_create_pango_layout) return NULL;
    void *layout = g_gtk.gtk_widget_create_pango_layout(widget, text ? text : "");
    void *desc = g_gtk.pango_font_description_new();
    g_gtk.pango_font_description_set_family(desc, mono ? "monospace" : "sans-serif");
    g_gtk.pango_font_description_set_weight(desc, weight > 0 ? weight : 400);
    g_gtk.pango_font_description_set_absolute_size(desc, font_size * (double)NUI_PANGO_SCALE);
    g_gtk.pango_layout_set_font_description(layout, desc);
    g_gtk.pango_font_description_free(desc);
    if (max_w > 0.0) {
        g_gtk.pango_layout_set_width(layout, (int)(max_w * (double)NUI_PANGO_SCALE));
        g_gtk.pango_layout_set_wrap(layout, NUI_PANGO_WRAP_WORD_CHAR);
    }
    if (truncate) g_gtk.pango_layout_set_ellipsize(layout, NUI_PANGO_ELLIPSIZE_END);
    if (g_gtk.pango_layout_set_alignment) g_gtk.pango_layout_set_alignment(layout, align);
    return layout;
}

/* ---------- Canvas Execution on Cairo ---------- */

static void nui_gtk_paint_canvas(NuiElem *el, void *snapshot) {
    if (!el || el->w <= 0.5 || el->h <= 0.5 || !g_gtk.gtk_snapshot_append_cairo) return;
    nui_record_canvas(el);
    NuiGskRect bounds = { { 0.0f, 0.0f }, { (float)el->w, (float)el->h } };
    void *cr = g_gtk.gtk_snapshot_append_cairo(snapshot, &bounds);
    if (!cr) return;

    const double pi2 = 6.28318530717958647692;
    for (int i = 0; i < el->canvas.cmd_len; i++) {
        const NuiCanvasCmd *c = &el->canvas.cmds[i];
        switch (c->op) {
            case NUI_COP_CLEAR:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_paint(cr);
                break;
            case NUI_COP_FILL_RECT:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_rectangle(cr, c->a, c->b, c->c, c->d);
                g_gtk.cairo_fill(cr);
                break;
            case NUI_COP_STROKE_RECT:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_set_line_width(cr, c->e > 0.0 ? c->e : 1.0);
                g_gtk.cairo_rectangle(cr, c->a, c->b, c->c, c->d);
                g_gtk.cairo_stroke(cr);
                break;
            case NUI_COP_FILL_RRECT:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                nui_cairo_rrect_path(cr, c->a, c->b, c->c, c->d, c->e);
                g_gtk.cairo_fill(cr);
                break;
            case NUI_COP_STROKE_RRECT:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_set_line_width(cr, c->f > 0.0 ? c->f : 1.0);
                nui_cairo_rrect_path(cr, c->a, c->b, c->c, c->d, c->e);
                g_gtk.cairo_stroke(cr);
                break;
            case NUI_COP_FILL_CIRCLE:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_new_sub_path(cr);
                g_gtk.cairo_arc(cr, c->a, c->b, c->c, 0.0, pi2);
                g_gtk.cairo_fill(cr);
                break;
            case NUI_COP_STROKE_CIRCLE:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_set_line_width(cr, c->d > 0.0 ? c->d : 1.0);
                g_gtk.cairo_new_sub_path(cr);
                g_gtk.cairo_arc(cr, c->a, c->b, c->c, 0.0, pi2);
                g_gtk.cairo_stroke(cr);
                break;
            case NUI_COP_LINE:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_set_line_width(cr, c->e > 0.0 ? c->e : 1.0);
                g_gtk.cairo_move_to(cr, c->a, c->b);
                g_gtk.cairo_line_to(cr, c->c, c->d);
                g_gtk.cairo_stroke(cr);
                break;
            case NUI_COP_FILL_GRAD_RECT: {
                double rad = (c->f - 90.0) * 3.14159265358979323846 / 180.0;
                double cx = c->a + c->c * 0.5, cy = c->b + c->d * 0.5;
                double dx = cos(rad) * c->c * 0.5, dy = sin(rad) * c->d * 0.5;
                void *pat = g_gtk.cairo_pattern_create_linear(cx - dx, cy - dy, cx + dx, cy + dy);
                g_gtk.cairo_pattern_add_color_stop_rgba(pat, 0.0, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_pattern_add_color_stop_rgba(pat, 1.0, c->col2.r, c->col2.g, c->col2.b, c->col2.a);
                g_gtk.cairo_set_source(cr, pat);
                nui_cairo_rrect_path(cr, c->a, c->b, c->c, c->d, c->e);
                g_gtk.cairo_fill(cr);
                g_gtk.cairo_pattern_destroy(pat);
                break;
            }
            case NUI_COP_FILL_TEXT:
                if (c->text && g_gtk.pango_cairo_create_layout) {
                    void *pl = g_gtk.pango_cairo_create_layout(cr);
                    void *desc = g_gtk.pango_font_description_new();
                    g_gtk.pango_font_description_set_family(desc, "sans-serif");
                    g_gtk.pango_font_description_set_absolute_size(desc, (c->c > 0.0 ? c->c : 13.0) * (double)NUI_PANGO_SCALE);
                    g_gtk.pango_layout_set_font_description(pl, desc);
                    g_gtk.pango_font_description_free(desc);
                    g_gtk.pango_layout_set_text(pl, c->text, -1);
                    g_gtk.cairo_save(cr);
                    g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                    g_gtk.cairo_move_to(cr, c->a, c->b);
                    g_gtk.pango_cairo_show_layout(cr, pl);
                    g_gtk.cairo_restore(cr);
                    g_gtk.g_object_unref(pl);
                }
                break;
            case NUI_COP_BEGIN_PATH: g_gtk.cairo_new_path(cr); break;
            case NUI_COP_MOVE_TO:    g_gtk.cairo_move_to(cr, c->a, c->b); break;
            case NUI_COP_LINE_TO:    g_gtk.cairo_line_to(cr, c->a, c->b); break;
            case NUI_COP_CLOSE_PATH: g_gtk.cairo_close_path(cr); break;
            case NUI_COP_FILL_PATH:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_fill(cr);
                break;
            case NUI_COP_STROKE_PATH:
                g_gtk.cairo_set_source_rgba(cr, c->col1.r, c->col1.g, c->col1.b, c->col1.a);
                g_gtk.cairo_set_line_width(cr, c->a > 0.0 ? c->a : 1.0);
                g_gtk.cairo_stroke(cr);
                break;
            case NUI_COP_SAVE:      g_gtk.cairo_save(cr); break;
            case NUI_COP_RESTORE:   g_gtk.cairo_restore(cr); break;
            case NUI_COP_TRANSLATE: g_gtk.cairo_translate(cr, c->a, c->b); break;
            case NUI_COP_SCALE:     g_gtk.cairo_scale(cr, c->a, c->b); break;
            case NUI_COP_ROTATE:    g_gtk.cairo_rotate(cr, c->a); break;
        }
    }
    g_gtk.cairo_destroy(cr);
}

/* ---------- GPU-Accelerated GSK Tree Snapshot ---------- */

static void nui_gtk_snapshot_elem(NuiWindow *win, void *root_widget, NuiElem *el, void *snapshot) {
    if (!el || el->style.display == NUI_DISPLAY_NONE) return;
    if (el->w <= 0.0 && el->h <= 0.0 && el->child_len == 0) return;

    const NuiStyle *st = &el->style;
    double opacity = el->a_opacity.inited ? el->a_opacity.cur : st->opacity;
    if (opacity <= 0.001) return;

    double scale = el->a_scale.inited ? el->a_scale.cur : st->scale;
    double tx = el->a_tx.inited ? el->a_tx.cur : st->translate_x;
    double ty = el->a_ty.inited ? el->a_ty.cur : st->translate_y;
    double rot = el->a_rot.inited ? el->a_rot.cur : st->rotate_deg;
    float radius = st->radius_full ? (float)(nui_fmind(el->w, el->h) * 0.5)
                                   : (float)(el->a_radius.inited ? el->a_radius.cur : st->radius);

    g_gtk.gtk_snapshot_save(snapshot);
    NuiGskPoint pos = { (float)(el->x + tx), (float)(el->y + ty) };
    g_gtk.gtk_snapshot_translate(snapshot, &pos);

    if (nui_fabsd(scale - 1.0) > 1e-4 || nui_fabsd(rot) > 1e-4) {
        NuiGskPoint mid = { (float)(el->w * 0.5), (float)(el->h * 0.5) };
        NuiGskPoint nmid = { -mid.x, -mid.y };
        g_gtk.gtk_snapshot_translate(snapshot, &mid);
        if (nui_fabsd(rot) > 1e-4) g_gtk.gtk_snapshot_rotate(snapshot, (float)rot);
        if (nui_fabsd(scale - 1.0) > 1e-4) g_gtk.gtk_snapshot_scale(snapshot, (float)scale, (float)scale);
        g_gtk.gtk_snapshot_translate(snapshot, &nmid);
    }

    int pushed_opacity = 0;
    if (opacity < 0.999) {
        g_gtk.gtk_snapshot_push_opacity(snapshot, opacity);
        pushed_opacity = 1;
    }

    NuiGskRect rect = { { 0.0f, 0.0f }, { (float)el->w, (float)el->h } };
    NuiGskRoundedRect rrect;
    nui_gsk_rrect_init(&rrect, 0.0f, 0.0f, (float)el->w, (float)el->h, radius);

    /* 1. Outset drop shadow (GPU GSK node) */
    if (st->has_shadow && el->w > 0.5 && el->h > 0.5) {
        NuiGdkRGBA scol = { st->shadow_color.r, st->shadow_color.g, st->shadow_color.b, st->shadow_color.a };
        g_gtk.gtk_snapshot_append_outset_shadow(
            snapshot, &rrect, &scol,
            (float)st->shadow_x, (float)st->shadow_y, (float)st->shadow_spread, (float)st->shadow_blur
        );
    }

    /* 2. Background fill or linear gradient */
    NuiGdkRGBA bg = {
        (float)(el->a_bg_r.inited ? el->a_bg_r.cur : st->bg.r),
        (float)(el->a_bg_g.inited ? el->a_bg_g.cur : st->bg.g),
        (float)(el->a_bg_b.inited ? el->a_bg_b.cur : st->bg.b),
        (float)(el->a_bg_a.inited ? el->a_bg_a.cur : (st->bg.set ? st->bg.a : 0.0f))
    };
    if (el->w > 0.5 && el->h > 0.5 && (st->has_grad || bg.alpha > 0.002f)) {
        if (radius > 0.1f) g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
        if (st->has_grad && st->grad_from.set && st->grad_to.set) {
            double rad = (st->grad_angle - 90.0) * 3.14159265358979323846 / 180.0;
            float cx = (float)(el->w * 0.5), cy = (float)(el->h * 0.5);
            float dx = (float)(cos(rad) * el->w * 0.5), dy = (float)(sin(rad) * el->h * 0.5);
            NuiGskPoint p0 = { cx - dx, cy - dy }, p1 = { cx + dx, cy + dy };
            NuiGskColorStop stops[2] = {
                { 0.0f, { st->grad_from.r, st->grad_from.g, st->grad_from.b, st->grad_from.a } },
                { 1.0f, { st->grad_to.r, st->grad_to.g, st->grad_to.b, st->grad_to.a } }
            };
            g_gtk.gtk_snapshot_append_linear_gradient(snapshot, &rect, &p0, &p1, stops, 2);
        } else {
            g_gtk.gtk_snapshot_append_color(snapshot, &bg, &rect);
        }
        if (radius > 0.1f) g_gtk.gtk_snapshot_pop(snapshot);
    }

    /* 3. Specialized interactive controls & content */
    NuiGdkRGBA fg = {
        (float)(el->a_fg_r.inited ? el->a_fg_r.cur : st->color.r),
        (float)(el->a_fg_g.inited ? el->a_fg_g.cur : st->color.g),
        (float)(el->a_fg_b.inited ? el->a_fg_b.cur : st->color.b),
        (float)(el->a_fg_a.inited ? el->a_fg_a.cur : st->color.a)
    };
    int is_dark = nui_win_effective_dark(win);

    if (el->kind == NUI_KIND_SWITCH) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : (el->checked ? 1.0 : 0.0);
        NuiColor off_c = is_dark ? nui_hex_u32(0x3f3f46, 1.0f) : nui_hex_u32(0xd4d4d8, 1.0f);
        NuiColor on_c  = nui_hex_u32(0x6366f1, 1.0f);
        NuiGdkRGBA track = {
            (float)(off_c.r + (on_c.r - off_c.r) * t),
            (float)(off_c.g + (on_c.g - off_c.g) * t),
            (float)(off_c.b + (on_c.b - off_c.b) * t),
            1.0f
        };
        g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
        g_gtk.gtk_snapshot_append_color(snapshot, &track, &rect);
        g_gtk.gtk_snapshot_pop(snapshot);
        float knob_d = (float)nui_fmaxd(8.0, el->h - 6.0);
        float kx = 3.0f + (float)((el->w - knob_d - 6.0) * t);
        NuiGskRoundedRect krr;
        nui_gsk_rrect_init(&krr, kx, 3.0f, knob_d, knob_d, knob_d * 0.5f);
        NuiGdkRGBA white = { 1.0f, 1.0f, 1.0f, 1.0f };
        NuiGdkRGBA ks = { 0.0f, 0.0f, 0.0f, 0.28f };
        g_gtk.gtk_snapshot_append_outset_shadow(snapshot, &krr, &ks, 0.0f, 1.0f, 0.0f, 3.0f);
        g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &krr);
        g_gtk.gtk_snapshot_append_color(snapshot, &white, &krr.bounds);
        g_gtk.gtk_snapshot_pop(snapshot);
    } else if (el->kind == NUI_KIND_CHECKBOX) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : (el->checked ? 1.0 : 0.0);
        NuiGdkRGBA fill = { 0.388f, 0.400f, 0.945f, (float)t };
        if (t > 0.01) {
            g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            g_gtk.gtk_snapshot_append_color(snapshot, &fill, &rect);
            g_gtk.gtk_snapshot_pop(snapshot);
            if (g_gtk.gtk_snapshot_append_cairo) {
                void *cr = g_gtk.gtk_snapshot_append_cairo(snapshot, &rect);
                g_gtk.cairo_set_source_rgba(cr, 1.0, 1.0, 1.0, t);
                g_gtk.cairo_set_line_width(cr, 2.2);
                g_gtk.cairo_move_to(cr, el->w * 0.24, el->h * 0.52);
                g_gtk.cairo_line_to(cr, el->w * 0.44, el->h * 0.72);
                g_gtk.cairo_line_to(cr, el->w * 0.78, el->h * 0.30);
                g_gtk.cairo_stroke(cr);
                g_gtk.cairo_destroy(cr);
            }
        } else {
            NuiGdkRGBA bc[4] = { { 0.45f, 0.45f, 0.50f, 1.0f }, { 0.45f, 0.45f, 0.50f, 1.0f }, { 0.45f, 0.45f, 0.50f, 1.0f }, { 0.45f, 0.45f, 0.50f, 1.0f } };
            float bw[4] = { 1.5f, 1.5f, 1.5f, 1.5f };
            g_gtk.gtk_snapshot_append_border(snapshot, &rrect, bw, bc);
        }
    } else if (el->kind == NUI_KIND_SLIDER) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : 0.0;
        float pad = 8.0f;
        float tw = (float)nui_fmaxd(1.0, el->w - pad * 2.0);
        float cy = (float)(el->h * 0.5);
        NuiGskRoundedRect tr;
        nui_gsk_rrect_init(&tr, pad, cy - 3.0f, tw, 6.0f, 3.0f);
        NuiGdkRGBA tc = is_dark ? (NuiGdkRGBA){ 0.24f, 0.24f, 0.28f, 1.0f } : (NuiGdkRGBA){ 0.85f, 0.85f, 0.88f, 1.0f };
        g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &tr);
        g_gtk.gtk_snapshot_append_color(snapshot, &tc, &tr.bounds);
        NuiGdkRGBA ac = { 0.388f, 0.400f, 0.945f, 1.0f };
        NuiGskRect fill_r = { { pad, cy - 3.0f }, { (float)(tw * t), 6.0f } };
        g_gtk.gtk_snapshot_append_color(snapshot, &ac, &fill_r);
        g_gtk.gtk_snapshot_pop(snapshot);
        float kx = pad + (float)(tw * t) - 8.0f;
        NuiGskRoundedRect krr;
        nui_gsk_rrect_init(&krr, kx, cy - 8.0f, 16.0f, 16.0f, 8.0f);
        NuiGdkRGBA white = { 1.0f, 1.0f, 1.0f, 1.0f };
        NuiGdkRGBA ks = { 0.0f, 0.0f, 0.0f, 0.35f };
        g_gtk.gtk_snapshot_append_outset_shadow(snapshot, &krr, &ks, 0.0f, 1.0f, 0.0f, 4.0f);
        NuiGdkRGBA ksh = { 0.0f, 0.0f, 0.0f, is_dark ? 0.45f : 0.22f };
        g_gtk.gtk_snapshot_append_outset_shadow(snapshot, &krr, &ksh, 0.0f, 1.0f, 0.0f, 3.0f);
        g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &krr);
        g_gtk.gtk_snapshot_append_color(snapshot, &white, &krr.bounds);
        g_gtk.gtk_snapshot_pop(snapshot);
        float kbw[4] = { 1.5f, 1.5f, 1.5f, 1.5f };
        NuiGdkRGBA k_accent = { 0.388f, 0.400f, 0.945f, 1.0f };
        NuiGdkRGBA kbc[4] = { k_accent, k_accent, k_accent, k_accent };
        g_gtk.gtk_snapshot_append_border(snapshot, &krr, kbw, kbc);
    } else if (el->kind == NUI_KIND_PROGRESS) {
        double t = el->a_thumb.inited ? nui_clampd(el->a_thumb.cur, 0.0, 1.0) : el->progress_val;
        if (t > 0.001 && el->w > 1.0) {
            NuiGskRoundedRect fr;
            nui_gsk_rrect_init(&fr, 0.0f, 0.0f, (float)(el->w * t), (float)el->h, radius);
            NuiGdkRGBA ac = st->color.set ? fg : (NuiGdkRGBA){ 0.388f, 0.400f, 0.945f, 1.0f };
            g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            g_gtk.gtk_snapshot_append_color(snapshot, &ac, &fr.bounds);
            g_gtk.gtk_snapshot_pop(snapshot);
        }
    } else if (el->kind == NUI_KIND_IMAGE && el->src && el->src[0]) {
        void *tex = nui_gtk_get_texture(el->src);
        if (tex) {
            if (radius > 0.1f) g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            g_gtk.gtk_snapshot_append_texture(snapshot, tex, &rect);
            if (radius > 0.1f) g_gtk.gtk_snapshot_pop(snapshot);
        }
    } else if (el->kind == NUI_KIND_CANVAS) {
        if (radius > 0.1f) g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
        nui_gtk_paint_canvas(el, snapshot);
        if (radius > 0.1f) g_gtk.gtk_snapshot_pop(snapshot);
    } else if (el->kind == NUI_KIND_WEBVIEW) {
        if (el->native_widget) {
            /* Real WebKitWebView composited inside GSK rounded clip (zero airspace!) */
            if (radius > 0.1f) g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            g_gtk.gtk_snapshot_save(snapshot);
            NuiGskPoint inv = { (float)-el->abs_x, (float)-el->abs_y };
            g_gtk.gtk_snapshot_translate(snapshot, &inv);
            g_gtk.gtk_widget_snapshot_child(root_widget, el->native_widget, snapshot);
            g_gtk.gtk_snapshot_restore(snapshot);
            if (radius > 0.1f) g_gtk.gtk_snapshot_pop(snapshot);
        } else {
            /* Clean native fallback card when libwebkitgtk-6.0.so.4 is not installed */
            NuiGdkRGBA card_bg = is_dark ? (NuiGdkRGBA){ 0.08f, 0.09f, 0.12f, 1.0f } : (NuiGdkRGBA){ 0.96f, 0.97f, 0.99f, 1.0f };
            g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            g_gtk.gtk_snapshot_append_color(snapshot, &card_bg, &rect);
            char msg[512];
            snprintf(msg, sizeof(msg), "WebView: %s\n\n(Install webkitgtk-6.0 for live inline rendering on Linux — automatically loaded via dlopen)",
                     (el->url && el->url[0]) ? el->url : "inline HTML");
            void *pl = nui_gtk_make_pango_layout(root_widget, msg, 13.5, 500, 0, nui_fmaxd(60.0, el->w - 48.0), NUI_TEXT_CENTER, 0);
            if (pl) {
                int pw = 0, ph = 0;
                g_gtk.pango_layout_get_pixel_size(pl, &pw, &ph);
                g_gtk.gtk_snapshot_save(snapshot);
                NuiGskPoint tp = { 24.0f, (float)nui_fmaxd(16.0, (el->h - ph) * 0.5) };
                g_gtk.gtk_snapshot_translate(snapshot, &tp);
                NuiGdkRGBA tc = is_dark ? (NuiGdkRGBA){ 0.72f, 0.75f, 0.85f, 1.0f } : (NuiGdkRGBA){ 0.25f, 0.27f, 0.35f, 1.0f };
                g_gtk.gtk_snapshot_append_layout(snapshot, pl, &tc);
                g_gtk.gtk_snapshot_restore(snapshot);
                g_gtk.g_object_unref(pl);
            }
            g_gtk.gtk_snapshot_pop(snapshot);
        }
    } else if ((el->kind == NUI_KIND_INPUT || el->kind == NUI_KIND_TEXTAREA) && el->native_widget) {
        if (g_gtk.gtk_widget_get_width && g_gtk.gtk_widget_get_width(el->native_widget) > 0) {
            g_gtk.gtk_snapshot_save(snapshot);
            NuiGskPoint inv = { (float)-el->abs_x, (float)-el->abs_y };
            g_gtk.gtk_snapshot_translate(snapshot, &inv);
            g_gtk.gtk_widget_snapshot_child(root_widget, el->native_widget, snapshot);
            g_gtk.gtk_snapshot_restore(snapshot);
        } else if (el->value && el->value[0]) {
            /* Paint crisp fallback text if snapshot occurs before first GTK allocation pass */
            void *pl = nui_gtk_make_pango_layout(root_widget, el->value, st->font_size, st->font_weight, st->font_mono, nui_fmaxd(1.0, el->w - 16.0), NUI_TEXT_LEFT, 1);
            if (pl) {
                int pw = 0, ph = 0;
                g_gtk.pango_layout_get_pixel_size(pl, &pw, &ph);
                g_gtk.gtk_snapshot_save(snapshot);
                NuiGskPoint tp = { 10.0f, (float)nui_fmaxd(2.0, (el->h - (double)ph) * 0.5) };
                g_gtk.gtk_snapshot_translate(snapshot, &tp);
                g_gtk.gtk_snapshot_append_layout(snapshot, pl, &fg);
                g_gtk.gtk_snapshot_restore(snapshot);
                g_gtk.g_object_unref(pl);
            }
        }
    } else if ((el->kind == NUI_KIND_TEXT || (el->kind == NUI_KIND_BUTTON && el->child_len == 0)) && el->text && el->text[0]) {
        double inner_w = nui_fmaxd(1.0, el->w - st->pad[1] - st->pad[3]);
        double inner_h = nui_fmaxd(1.0, el->h - st->pad[0] - st->pad[2]);
        int align = st->text_align;
        if (el->kind == NUI_KIND_BUTTON && !st->text_align_set) {
            if (st->justify == NUI_JUSTIFY_START) align = NUI_TEXT_LEFT;
            else if (st->justify == NUI_JUSTIFY_END) align = NUI_TEXT_RIGHT;
            else align = NUI_TEXT_CENTER;
        }
        void *pl = nui_gtk_make_pango_layout(root_widget, el->text, st->font_size, st->font_weight, st->font_mono, inner_w, align, st->truncate);
        if (pl) {
            int pw = 0, ph = 0;
            g_gtk.pango_layout_get_pixel_size(pl, &pw, &ph);
            float tx_off = (float)st->pad[3];
            float ty_off = (float)st->pad[0];
            if (el->kind == NUI_KIND_BUTTON) ty_off = (float)(st->pad[0] + nui_fmaxd(0.0, (inner_h - (double)ph) * 0.5));
            g_gtk.gtk_snapshot_save(snapshot);
            NuiGskPoint tp = { tx_off, ty_off };
            g_gtk.gtk_snapshot_translate(snapshot, &tp);
            g_gtk.gtk_snapshot_append_layout(snapshot, pl, &fg);
            g_gtk.gtk_snapshot_restore(snapshot);
            g_gtk.g_object_unref(pl);
        }
    }

    /* 4. Children (with overflow clip & scroll translation) */
    if (el->child_len > 0) {
        int clipped = (st->overflow_x != NUI_OVERFLOW_VISIBLE || st->overflow_y != NUI_OVERFLOW_VISIBLE);
        if (clipped) {
            if (radius > 0.1f) g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &rrect);
            else g_gtk.gtk_snapshot_push_clip(snapshot, &rect);
        }
        int scrolled = (nui_fabsd(el->scroll_x) > 0.1 || nui_fabsd(el->scroll_y) > 0.1);
        if (scrolled) {
            g_gtk.gtk_snapshot_save(snapshot);
            NuiGskPoint sp = { (float)-el->scroll_x, (float)-el->scroll_y };
            g_gtk.gtk_snapshot_translate(snapshot, &sp);
        }
        for (int i = 0; i < el->child_len; i++) {
            nui_gtk_snapshot_elem(win, root_widget, el->children[i], snapshot);
        }
        if (scrolled) g_gtk.gtk_snapshot_restore(snapshot);

        /* Subtle native-style overlay scrollbar when scrollable */
        if (st->overflow_y == NUI_OVERFLOW_SCROLL && el->content_h > el->h + 1.0) {
            double ratio = el->h / el->content_h;
            float bar_h = (float)nui_fmaxd(24.0, (el->h - 8.0) * ratio);
            double max_sy = el->content_h - el->h;
            float bar_y = 4.0f + (float)(((el->h - 8.0) - bar_h) * (el->scroll_y / max_sy));
            NuiGskRoundedRect sbr;
            nui_gsk_rrect_init(&sbr, (float)(el->w - 7.0), bar_y, 4.0f, bar_h, 2.0f);
            NuiGdkRGBA sbc = is_dark ? (NuiGdkRGBA){ 1.0f, 1.0f, 1.0f, 0.22f } : (NuiGdkRGBA){ 0.0f, 0.0f, 0.0f, 0.22f };
            g_gtk.gtk_snapshot_push_rounded_clip(snapshot, &sbr);
            g_gtk.gtk_snapshot_append_color(snapshot, &sbc, &sbr.bounds);
            g_gtk.gtk_snapshot_pop(snapshot);
        }
        if (clipped) g_gtk.gtk_snapshot_pop(snapshot);
    }

    /* 5. Borders (painted over content edges via GSK border node) */
    float bw[4] = { (float)st->border_w[0], (float)st->border_w[1], (float)st->border_w[2], (float)st->border_w[3] };
    if ((bw[0] > 0.0f || bw[1] > 0.0f || bw[2] > 0.0f || bw[3] > 0.0f) && el->w > 0.5 && el->h > 0.5) {
        NuiGdkRGBA bc_one = {
            (float)(el->a_bd_r.inited ? el->a_bd_r.cur : st->border_color.r),
            (float)(el->a_bd_g.inited ? el->a_bd_g.cur : st->border_color.g),
            (float)(el->a_bd_b.inited ? el->a_bd_b.cur : st->border_color.b),
            (float)(el->a_bd_a.inited ? el->a_bd_a.cur : (st->border_color.set ? st->border_color.a : 0.25f))
        };
        NuiGdkRGBA bc[4] = { bc_one, bc_one, bc_one, bc_one };
        g_gtk.gtk_snapshot_append_border(snapshot, &rrect, bw, bc);
    }

    if (pushed_opacity) g_gtk.gtk_snapshot_pop(snapshot);
    g_gtk.gtk_snapshot_restore(snapshot);
}

/* ---------- Native Hosted Widgets (GtkEntry, GtkTextView, WebKitWebView) ---------- */

static void nui_gtk_on_entry_changed(void *editable, void *user_data) {
    NuiElem *el = (NuiElem *)user_data;
    if (!el || !g_gtk.gtk_editable_get_text) return;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(editable, "grace-win");
    if (!win) return;
    if (g_gtk.g_object_get_data(editable, "grace-syncing")) return;
    const char *txt = g_gtk.gtk_editable_get_text(editable);
    nui_dispatch_input_change(win, el, txt ? txt : "");
}

static void nui_gtk_on_entry_activate(void *entry, void *user_data) {
    NuiElem *el = (NuiElem *)user_data;
    if (!el) return;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(entry, "grace-win");
    if (win) nui_dispatch_input_submit(win, el);
}

static void nui_gtk_on_textbuf_changed(void *buf, void *user_data) {
    NuiElem *el = (NuiElem *)user_data;
    if (!el || !g_gtk.gtk_text_buffer_get_bounds || !g_gtk.gtk_text_buffer_get_text) return;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(buf, "grace-win");
    if (!win) return;
    if (g_gtk.g_object_get_data(buf, "grace-syncing")) return;
    char s_iter[80], e_iter[80];
    g_gtk.gtk_text_buffer_get_bounds(buf, s_iter, e_iter);
    char *txt = g_gtk.gtk_text_buffer_get_text(buf, s_iter, e_iter, 0);
    nui_dispatch_input_change(win, el, txt ? txt : "");
    if (txt && g_gtk.g_free) g_gtk.g_free(txt);
}

static void nui_gtk_on_webkit_msg(void *ucm, void *js_val, void *user_data) {
    (void)ucm;
    NuiElem *el = (NuiElem *)user_data;
    if (!el || !js_val || !g_gtk.jsc_value_to_string) return;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(el->native_widget, "grace-win");
    if (!win) return;
    char *s = g_gtk.jsc_value_to_string(js_val);
    nui_dispatch_webview_message(win, el, s ? s : "");
    if (s && g_gtk.g_free) g_gtk.g_free(s);
}

static void nui_gtk_alloc_child(void *child, double x, double y, double w, double h) {
    if (!child || !g_gtk.gtk_widget_allocate) return;
    int iw = (int)nui_fmaxd(1.0, w);
    int ih = (int)nui_fmaxd(1.0, h);
    if (g_gtk.gtk_widget_measure) {
        int mn = 0, nat = 0, mbl = 0, nbl = 0;
        g_gtk.gtk_widget_measure(child, 0, -1, &mn, &nat, &mbl, &nbl);
        g_gtk.gtk_widget_measure(child, 1, iw, &mn, &nat, &mbl, &nbl);
    }
    NuiGskPoint pt = { (float)x, (float)y };
    void *tr = g_gtk.gsk_transform_translate(NULL, &pt);
    g_gtk.gtk_widget_allocate(child, iw, ih, -1, tr);
}

static void nui_gtk_sync_natives_rec(NuiWindow *win, NuiElem *el, int do_alloc, int *has_native) {
    if (!win || !el || !win->plat_view) return;

    if (el->kind == NUI_KIND_INPUT) {
        if (!el->native_widget && g_gtk.gtk_entry_new) {
            void *entry = g_gtk.gtk_entry_new();
            g_gtk.gtk_widget_add_css_class(entry, "grace-input");
            g_gtk.gtk_widget_set_parent(entry, win->plat_view);
            g_gtk.g_object_set_data(entry, "grace-win", win);
            g_gtk.g_signal_connect_data(entry, "changed", (void *)nui_gtk_on_entry_changed, el, NULL, 0);
            g_gtk.g_signal_connect_data(entry, "activate", (void *)nui_gtk_on_entry_activate, el, NULL, 0);
            el->native_widget = entry;
        }
        if (el->native_widget) {
            *has_native = 1;
            if (g_gtk.gtk_widget_add_css_class && g_gtk.gtk_widget_remove_css_class) {
                int dark = nui_win_effective_dark(win);
                g_gtk.gtk_widget_remove_css_class(el->native_widget, dark ? "grace-light" : "grace-dark");
                g_gtk.gtk_widget_add_css_class(el->native_widget, dark ? "grace-dark" : "grace-light");
            }
            g_gtk.gtk_entry_set_placeholder_text(el->native_widget, el->placeholder ? el->placeholder : "");
            g_gtk.gtk_entry_set_visibility(el->native_widget, el->is_password ? 0 : 1);
            const char *cur = g_gtk.gtk_editable_get_text(el->native_widget);
            if (el->value && (!cur || strcmp(cur, el->value) != 0)) {
                g_gtk.g_object_set_data(el->native_widget, "grace-syncing", (void *)1);
                g_gtk.gtk_editable_set_text(el->native_widget, el->value);
                g_gtk.g_object_set_data(el->native_widget, "grace-syncing", NULL);
            }
            int vis = (el->style.display != NUI_DISPLAY_NONE && el->w > 1.0 && el->h > 1.0);
            g_gtk.gtk_widget_set_visible(el->native_widget, vis);
            if (vis && do_alloc) {
                nui_gtk_alloc_child(el->native_widget, el->abs_x + 2.0, el->abs_y + 2.0, el->w - 4.0, el->h - 4.0);
            }
        }
    } else if (el->kind == NUI_KIND_TEXTAREA) {
        if (!el->native_widget && g_gtk.gtk_scrolled_window_new && g_gtk.gtk_text_view_new) {
            void *sw = g_gtk.gtk_scrolled_window_new();
            void *tv = g_gtk.gtk_text_view_new();
            g_gtk.gtk_widget_add_css_class(tv, "grace-textarea");
            g_gtk.gtk_text_view_set_wrap_mode(tv, 3); /* GTK_WRAP_WORD_CHAR */
            g_gtk.gtk_scrolled_window_set_child(sw, tv);
            g_gtk.gtk_widget_set_parent(sw, win->plat_view);
            void *buf = g_gtk.gtk_text_view_get_buffer(tv);
            g_gtk.g_object_set_data(buf, "grace-win", win);
            g_gtk.g_signal_connect_data(buf, "changed", (void *)nui_gtk_on_textbuf_changed, el, NULL, 0);
            el->native_widget = sw;
            el->native_aux = tv;
        }
        if (el->native_widget && el->native_aux) {
            *has_native = 1;
            if (g_gtk.gtk_widget_add_css_class && g_gtk.gtk_widget_remove_css_class) {
                int dark = nui_win_effective_dark(win);
                g_gtk.gtk_widget_remove_css_class(el->native_aux, dark ? "grace-light" : "grace-dark");
                g_gtk.gtk_widget_add_css_class(el->native_aux, dark ? "grace-dark" : "grace-light");
            }
            void *buf = g_gtk.gtk_text_view_get_buffer(el->native_aux);
            char s_it[80], e_it[80];
            g_gtk.gtk_text_buffer_get_bounds(buf, s_it, e_it);
            char *cur = g_gtk.gtk_text_buffer_get_text(buf, s_it, e_it, 0);
            if (el->value && (!cur || strcmp(cur, el->value) != 0)) {
                g_gtk.g_object_set_data(buf, "grace-syncing", (void *)1);
                g_gtk.gtk_text_buffer_set_text(buf, el->value, -1);
                g_gtk.g_object_set_data(buf, "grace-syncing", NULL);
            }
            if (cur && g_gtk.g_free) g_gtk.g_free(cur);
            int vis = (el->style.display != NUI_DISPLAY_NONE && el->w > 1.0 && el->h > 1.0);
            g_gtk.gtk_widget_set_visible(el->native_widget, vis);
            if (vis && do_alloc) {
                nui_gtk_alloc_child(el->native_widget, el->abs_x + 4.0, el->abs_y + 4.0, el->w - 8.0, el->h - 8.0);
            }
        }
    } else if (el->kind == NUI_KIND_WEBVIEW) {
        if (!el->native_widget && nui_gtk_load_webkit()) {
            void *wv = g_gtk.webkit_web_view_new();
            g_gtk.gtk_widget_set_parent(wv, win->plat_view);
            g_gtk.g_object_set_data(wv, "grace-win", win);
            if (g_gtk.webkit_web_view_get_user_content_manager) {
                void *ucm = g_gtk.webkit_web_view_get_user_content_manager(wv);
                if (ucm && g_gtk.webkit_user_content_manager_register_script_message_handler) {
                    g_gtk.webkit_user_content_manager_register_script_message_handler(ucm, "grace", NULL);
                    g_gtk.g_signal_connect_data(ucm, "script-message-received::grace", (void *)nui_gtk_on_webkit_msg, el, NULL, 0);
                }
                if (ucm && g_gtk.webkit_user_script_new && g_gtk.webkit_user_content_manager_add_script) {
                    const char *shim = "window.grace={postMessage:function(m){window.webkit.messageHandlers.grace.postMessage(String(m));}};";
                    void *us = g_gtk.webkit_user_script_new(shim, 0, 0, NULL, NULL);
                    g_gtk.webkit_user_content_manager_add_script(ucm, us);
                    if (g_gtk.webkit_user_script_unref) g_gtk.webkit_user_script_unref(us);
                }
            }
            el->native_widget = wv;
        }
        if (el->native_widget) {
            *has_native = 1;
            if (el->html && el->html[0] && (!el->last_loaded_html || strcmp(el->last_loaded_html, el->html) != 0)) {
                nui_set_str(&el->last_loaded_html, el->html);
                if (g_gtk.webkit_web_view_load_html) g_gtk.webkit_web_view_load_html(el->native_widget, el->html, "https://grace.local/");
            } else if (el->url && el->url[0] && (!el->last_loaded_url || strcmp(el->last_loaded_url, el->url) != 0)) {
                nui_set_str(&el->last_loaded_url, el->url);
                if (g_gtk.webkit_web_view_load_uri) g_gtk.webkit_web_view_load_uri(el->native_widget, el->url);
            }
            int vis = (el->style.display != NUI_DISPLAY_NONE && el->w > 1.0 && el->h > 1.0);
            g_gtk.gtk_widget_set_visible(el->native_widget, vis);
            if (vis && do_alloc) {
                nui_gtk_alloc_child(el->native_widget, el->abs_x, el->abs_y, el->w, el->h);
            }
        }
    }

    for (int i = 0; i < el->child_len; i++) {
        nui_gtk_sync_natives_rec(win, el->children[i], do_alloc, has_native);
    }
}

static int g_gtk_in_size_allocate = 0;

/* ---------- Custom `GraceRootView` GtkWidget Subclass ---------- */

static void nui_gtk_root_measure(void *widget, int orientation, int for_size, int *min_sz, int *nat_sz, int *min_bl, int *nat_bl) {
    (void)for_size;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(widget, "grace-win");
    int nat = (orientation == 0) ? (int)(win ? win->width : 800) : (int)(win ? win->height : 600);
    int mn = (orientation == 0) ? (int)(win && win->min_w > 0 ? win->min_w : 100)
                                : (int)(win && win->min_h > 0 ? win->min_h : 80);
    if (min_sz) *min_sz = mn;
    if (nat_sz) *nat_sz = nat > mn ? nat : mn;
    if (min_bl) *min_bl = -1;
    if (nat_bl) *nat_bl = -1;
}

static void nui_gtk_root_size_allocate(void *widget, int width, int height, int baseline) {
    (void)baseline;
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(widget, "grace-win");
    if (!win) return;
    if (width > 0) win->width = width;
    if (height > 0) win->height = height;
    if (g_gtk.gtk_widget_get_scale_factor) {
        int sf = g_gtk.gtk_widget_get_scale_factor(widget);
        win->scale = sf > 0 ? (double)sf : 1.0;
    }
    win->layout_dirty = 1;
    g_gtk_in_size_allocate = 1;
    nui_win_prepare_frame(win);
    g_gtk_in_size_allocate = 0;
}

static void nui_gtk_root_snapshot(void *widget, void *snapshot) {
    NuiWindow *win = (NuiWindow *)g_gtk.g_object_get_data(widget, "grace-win");
    if (!win) return;
    nui_win_prepare_frame(win);
    if (win->root) nui_gtk_snapshot_elem(win, widget, win->root, snapshot);
}

static void nui_gtk_root_class_init(void *klass, void *data) {
    (void)data;
    char *k = (char *)klass;
    *(void (**)(void *, int, int, int))(k + NUI_GTK_OFF_SIZE_ALLOCATE) = nui_gtk_root_size_allocate;
    *(void (**)(void *, int, int, int *, int *, int *, int *))(k + NUI_GTK_OFF_MEASURE) = nui_gtk_root_measure;
    *(void (**)(void *, void *))(k + NUI_GTK_OFF_SNAPSHOT) = nui_gtk_root_snapshot;
}

static void nui_gtk_root_instance_init(void *inst, void *klass) {
    (void)inst; (void)klass;
}

static NuiGType nui_gtk_get_root_type(void) {
    if (g_grace_root_gtype != 0) return g_grace_root_gtype;
    NuiGType parent = g_gtk.gtk_widget_get_type();
    NuiGTypeQuery q;
    memset(&q, 0, sizeof(q));
    g_gtk.g_type_query(parent, &q);
    g_grace_root_gtype = g_gtk.g_type_register_static_simple(
        parent, "GraceRootView",
        q.class_size, nui_gtk_root_class_init,
        q.instance_size, nui_gtk_root_instance_init, 0
    );
    return g_grace_root_gtype;
}

/* ---------- GTK 4 Event Controller Callbacks & Frame Clock ---------- */

static void nui_gtk_on_motion(void *ctrl, double x, double y, void *user_data) {
    (void)ctrl;
    NuiWindow *win = (NuiWindow *)user_data;
    nui_dispatch_hover(win, x, y);
    if (win && win->plat_view && g_gtk.gtk_widget_set_cursor_from_name) {
        const char *cur = (win->hovered_el && win->hovered_el->style.cursor_pointer) ? "pointer" : "default";
        g_gtk.gtk_widget_set_cursor_from_name(win->plat_view, cur);
    }
}

static void nui_gtk_on_leave(void *ctrl, void *user_data) {
    (void)ctrl;
    NuiWindow *win = (NuiWindow *)user_data;
    nui_dispatch_hover(win, -1e6, -1e6);
}

static void nui_gtk_on_pressed(void *gesture, int n_press, double x, double y, void *user_data) {
    (void)gesture; (void)n_press;
    NuiWindow *win = (NuiWindow *)user_data;
    if (win && win->plat_view && g_gtk.gtk_widget_grab_focus) g_gtk.gtk_widget_grab_focus(win->plat_view);
    nui_dispatch_pointer_down(win, x, y);
}

static void nui_gtk_on_released(void *gesture, int n_press, double x, double y, void *user_data) {
    (void)gesture; (void)n_press;
    nui_dispatch_pointer_up((NuiWindow *)user_data, x, y);
}

static NuiGBool nui_gtk_on_scroll(void *ctrl, double dx, double dy, void *user_data) {
    (void)ctrl;
    NuiWindow *win = (NuiWindow *)user_data;
    if (!win) return 0;
    double px = win->hovered_el ? (win->hovered_el->abs_x + win->hovered_el->w * 0.5) : (win->width * 0.5);
    double py = win->hovered_el ? (win->hovered_el->abs_y + win->hovered_el->h * 0.5) : (win->height * 0.5);
    nui_dispatch_scroll(win, px, py, dx * 36.0, dy * 36.0);
    return 1;
}

static int64_t nui_gtk_map_mods(NuiGUint state) {
    int64_t m = 0;
    if (state & NUI_GDK_SHIFT_MASK) m |= 1;
    if (state & NUI_GDK_CONTROL_MASK) m |= 2;
    if (state & NUI_GDK_ALT_MASK) m |= 4;
    if (state & NUI_GDK_SUPER_MASK) m |= 8;
    return m;
}

static NuiGBool nui_gtk_on_key_pressed(void *ctrl, NuiGUint keyval, NuiGUint keycode, NuiGUint state, void *user_data) {
    (void)ctrl; (void)keycode;
    NuiWindow *win = (NuiWindow *)user_data;
    const char *kn = g_gtk.gdk_keyval_name ? g_gtk.gdk_keyval_name(keyval) : "";
    if (!kn) kn = "";
    if (strcmp(kn, "Return") == 0) kn = "Enter";
    else if (strcmp(kn, "Up") == 0) kn = "ArrowUp";
    else if (strcmp(kn, "Down") == 0) kn = "ArrowDown";
    else if (strcmp(kn, "Left") == 0) kn = "ArrowLeft";
    else if (strcmp(kn, "Right") == 0) kn = "ArrowRight";
    nui_dispatch_key(win, kn, kn, nui_gtk_map_mods(state), 1);
    return 0;
}

static NuiGBool nui_gtk_on_close_request(void *gwin, void *user_data) {
    (void)gwin;
    NuiWindow *win = (NuiWindow *)user_data;
    if (win) {
        win->closed = 1;
        if (win->on_close_cb) nui_call_closure0(win->on_close_cb);
    }
    return 0;
}

static NuiGBool nui_gtk_frame_tick(void *widget, void *frame_clock, void *user_data) {
    (void)widget;
    NuiWindow *win = (NuiWindow *)user_data;
    if (!win || win->closed) return 0;
    int64_t now_us = g_gtk.gdk_frame_clock_get_frame_time ? g_gtk.gdk_frame_clock_get_frame_time(frame_clock) : 0;
    int64_t prev_us = (int64_t)(uintptr_t)win->plat_aux;
    double dt_ms = (prev_us > 0 && now_us > prev_us) ? ((double)(now_us - prev_us) / 1000.0) : 16.666;
    if (dt_ms > 50.0) dt_ms = 50.0;
    win->plat_aux = (void *)(uintptr_t)now_us;
    int more = nui_win_tick_animations(win, dt_ms);
    if (!more) {
        win->anim_tick_active = 0;
        win->plat_aux = NULL;
        return 0; /* G_SOURCE_REMOVE — 0% CPU when idle! */
    }
    return 1; /* G_SOURCE_CONTINUE */
}

static NuiGBool nui_gtk_anim_timeout_cb(void *user_data) {
    NuiWindow *win = (NuiWindow *)user_data;
    if (!win || win->closed) return 0;
    int more = nui_win_tick_animations(win, 16.0);
    if (!more) {
        win->anim_tick_active = 0;
        win->plat_aux = NULL;
        return 0;
    }
    return 1;
}

static NuiGBool nui_gtk_timer_cb(void *user_data) {
    NuiTimer *t = (NuiTimer *)user_data;
    if (!t || t->cancelled) return 0;
    if (!t->repeating) {
        t->cancelled = 1;
        t->plat_handle = NULL;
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
    return t->repeating && !t->cancelled ? 1 : 0;
}

static void nui_gtk_install_base_css(void) {
    if (!g_gtk.gtk_css_provider_new || !g_gtk.gdk_display_get_default) return;
    void *disp = g_gtk.gdk_display_get_default();
    if (!disp) return;
    void *prov = g_gtk.gtk_css_provider_new();
    const char *css =
        ".grace-input { background: transparent; border: none; box-shadow: none; outline: none; min-height: 0; padding: 0 6px; }\n"
        ".grace-input.grace-dark, .grace-input.grace-dark text { color: #f4f4f5; caret-color: #818cf8; }\n"
        ".grace-input.grace-light, .grace-input.grace-light text { color: #18181b; caret-color: #4f46e5; }\n"
        ".grace-input:focus-within { outline: none; box-shadow: none; }\n"
        ".grace-textarea, .grace-textarea text { background: transparent; border: none; outline: none; }\n"
        ".grace-textarea.grace-dark, .grace-textarea.grace-dark text { color: #f4f4f5; caret-color: #818cf8; }\n"
        ".grace-textarea.grace-light, .grace-textarea.grace-light text { color: #18181b; caret-color: #4f46e5; }\n";
    if (g_gtk.gtk_css_provider_load_from_string) g_gtk.gtk_css_provider_load_from_string(prov, css);
    else if (g_gtk.gtk_css_provider_load_from_data) g_gtk.gtk_css_provider_load_from_data(prov, css, -1);
    g_gtk.gtk_style_context_add_provider_for_display(disp, prov, 600); /* GTK_STYLE_PROVIDER_PRIORITY_APPLICATION */
    g_gtk.g_object_unref(prov);
}

static void nui_gtk_on_activate(void *gapp, void *user_data) {
    (void)gapp;
    NuiApp *app = (NuiApp *)user_data;
    if (!app) return;
    nui_gtk_install_base_css();
    for (int i = 0; i < app->win_len; i++) {
        if (app->windows[i] && !app->windows[i]->plat_win) {
            nui_plat_win_create(app->windows[i]);
        }
    }
}

/* ---------- Platform Hook Implementations (Linux GDK 4 / GTK 4) ---------- */

static const char *nui_plat_name(void) {
    return nui_gtk_load_libs() ? "gtk4" : "headless";
}

static int nui_plat_webview_available(void) {
    return nui_gtk_load_libs() && nui_gtk_load_webkit();
}

static int nui_plat_app_init(NuiApp *app) {
    if (!nui_gtk_load_libs()) return 0;
    if (!getenv("DISPLAY") && !getenv("WAYLAND_DISPLAY")) return 0;
    void *gapp = g_gtk.gtk_application_new("dev.grace.nativeui", 0);
    if (!gapp) return 0;
    app->plat_app = gapp;
    g_gtk.g_signal_connect_data(gapp, "activate", (void *)nui_gtk_on_activate, app, NULL, 0);
    return 1;
}

static int nui_plat_app_run(NuiApp *app) {
    if (!app || !app->plat_app || !g_gtk.g_application_run) return 0;
    int rc = g_gtk.g_application_run(app->plat_app, 0, NULL);
    g_gtk.g_object_unref(app->plat_app);
    app->plat_app = NULL;
    return rc;
}

static void nui_plat_app_quit(NuiApp *app) {
    if (app && app->plat_app && g_gtk.g_application_quit) {
        g_gtk.g_application_quit(app->plat_app);
    }
}

static int nui_plat_is_dark(NuiApp *app) {
    (void)app;
    const char *env_theme = getenv("GTK_THEME");
    if (env_theme && strstr(env_theme, "dark")) return 1;
    if (g_gtk.ok && g_gtk.gtk_settings_get_default && g_gtk.g_object_get) {
        void *s = g_gtk.gtk_settings_get_default();
        if (s) {
            NuiGBool pref_dark = 0;
            g_gtk.g_object_get(s, "gtk-application-prefer-dark-theme", &pref_dark, NULL);
            if (pref_dark) return 1;
        }
    }
    return 1; /* Modern Linux dark-first default */
}

typedef struct NuiGtkAsyncStr {
    int done;
    char *val;
} NuiGtkAsyncStr;

static void nui_gtk_clip_ready(void *source, void *res, void *user_data) {
    NuiGtkAsyncStr *st = (NuiGtkAsyncStr *)user_data;
    if (g_gtk.gdk_clipboard_read_text_finish) {
        char *txt = g_gtk.gdk_clipboard_read_text_finish(source, res, NULL);
        st->val = nui_strdup(txt);
        if (txt && g_gtk.g_free) g_gtk.g_free(txt);
    }
    st->done = 1;
}

static char *nui_plat_clipboard_get(NuiApp *app) {
    if (!g_gtk.ok || !g_gtk.gdk_display_get_default || !g_gtk.gdk_display_get_clipboard ||
        !g_gtk.gdk_clipboard_read_text_async || !g_gtk.g_main_context_default) {
        return nui_strdup(app && app->headless_clipboard ? app->headless_clipboard : "");
    }
    void *disp = g_gtk.gdk_display_get_default();
    if (!disp) return nui_strdup(app && app->headless_clipboard ? app->headless_clipboard : "");
    void *cb = g_gtk.gdk_display_get_clipboard(disp);
    if (!cb) return nui_strdup("");
    NuiGtkAsyncStr st = { 0, NULL };
    g_gtk.gdk_clipboard_read_text_async(cb, NULL, nui_gtk_clip_ready, &st);
    void *ctx = g_gtk.g_main_context_default();
    for (int iter = 0; !st.done && iter < 400; iter++) {
        g_gtk.g_main_context_iteration(ctx, 1);
    }
    return st.val ? st.val : nui_strdup("");
}

static void nui_plat_clipboard_set(NuiApp *app, const char *text) {
    (void)app;
    if (!g_gtk.ok || !g_gtk.gdk_display_get_default || !g_gtk.gdk_display_get_clipboard || !g_gtk.gdk_clipboard_set_text) return;
    void *disp = g_gtk.gdk_display_get_default();
    if (!disp) return;
    void *cb = g_gtk.gdk_display_get_clipboard(disp);
    if (cb) g_gtk.gdk_clipboard_set_text(cb, text ? text : "");
}

static int nui_plat_open_url(const char *url) {
    if (!url || !url[0]) return 0;
    pid_t pid = fork();
    if (pid == 0) {
        execlp("xdg-open", "xdg-open", url, (char *)NULL);
        _exit(127);
    }
    return pid > 0 ? 1 : 0;
}

static void nui_plat_win_create(NuiWindow *win) {
    if (!win || !win->app || !win->app->plat_app || !g_gtk.ok) return;
    void *gwin = g_gtk.gtk_application_window_new(win->app->plat_app);
    win->plat_win = gwin;
    g_gtk.gtk_window_set_title(gwin, win->title ? win->title : "Grace App");
    g_gtk.gtk_window_set_default_size(gwin, (int)win->width, (int)win->height);
    g_gtk.gtk_window_set_resizable(gwin, win->resizable);
    g_gtk.gtk_window_set_decorated(gwin, win->decorated && win->titlebar_style != 2);

    NuiGType rtype = nui_gtk_get_root_type();
    void *root_view = g_gtk.g_object_new(rtype, NULL);
    win->plat_view = root_view;
    g_gtk.g_object_set_data(root_view, "grace-win", win);
    g_gtk.gtk_widget_set_focusable(root_view, 1);
    if (win->min_w > 0 || win->min_h > 0) {
        g_gtk.gtk_widget_set_size_request(root_view, (int)win->min_w, (int)win->min_h);
    }

    /* Attach GTK 4 event controllers */
    void *motion = g_gtk.gtk_event_controller_motion_new();
    g_gtk.g_signal_connect_data(motion, "motion", (void *)nui_gtk_on_motion, win, NULL, 0);
    g_gtk.g_signal_connect_data(motion, "leave", (void *)nui_gtk_on_leave, win, NULL, 0);
    g_gtk.gtk_widget_add_controller(root_view, motion);

    void *click = g_gtk.gtk_gesture_click_new();
    g_gtk.g_signal_connect_data(click, "pressed", (void *)nui_gtk_on_pressed, win, NULL, 0);
    g_gtk.g_signal_connect_data(click, "released", (void *)nui_gtk_on_released, win, NULL, 0);
    g_gtk.gtk_widget_add_controller(root_view, click);

    void *scroll = g_gtk.gtk_event_controller_scroll_new(3); /* BOTH_AXES */
    g_gtk.g_signal_connect_data(scroll, "scroll", (void *)nui_gtk_on_scroll, win, NULL, 0);
    g_gtk.gtk_widget_add_controller(root_view, scroll);

    void *keyc = g_gtk.gtk_event_controller_key_new();
    g_gtk.g_signal_connect_data(keyc, "key-pressed", (void *)nui_gtk_on_key_pressed, win, NULL, 0);
    g_gtk.gtk_widget_add_controller(root_view, keyc);

    g_gtk.g_signal_connect_data(gwin, "close-request", (void *)nui_gtk_on_close_request, win, NULL, 0);
    g_gtk.gtk_window_set_child(gwin, root_view);
    nui_win_prepare_frame(win);
    g_gtk.gtk_window_present(gwin);
}

static void nui_plat_win_update_meta(NuiWindow *win) {
    if (!win || !win->plat_win || !g_gtk.ok) return;
    g_gtk.gtk_window_set_title(win->plat_win, win->title ? win->title : "Grace App");
    g_gtk.gtk_window_set_default_size(win->plat_win, (int)win->width, (int)win->height);
    g_gtk.gtk_window_set_resizable(win->plat_win, win->resizable);
    g_gtk.gtk_window_set_decorated(win->plat_win, win->decorated && win->titlebar_style != 2);
    if (win->plat_view && (win->min_w > 0 || win->min_h > 0)) {
        g_gtk.gtk_widget_set_size_request(win->plat_view, (int)win->min_w, (int)win->min_h);
    }
}

static void nui_plat_win_request_redraw(NuiWindow *win) {
    if (win && win->plat_view && g_gtk.gtk_widget_queue_draw) {
        g_gtk.gtk_widget_queue_draw(win->plat_view);
    }
}

static void nui_plat_win_ensure_anim(NuiWindow *win) {
    if (!win || !win->plat_view || win->anim_tick_active) return;
    win->anim_tick_active = 1;
    win->plat_aux = NULL;
    if (g_gtk.g_timeout_add) {
        /* 16ms main-loop driver works reliably even if Wayland throttles occluded frame callbacks */
        g_gtk.g_timeout_add(16, nui_gtk_anim_timeout_cb, win);
    } else if (g_gtk.gtk_widget_add_tick_callback) {
        g_gtk.gtk_widget_add_tick_callback(win->plat_view, nui_gtk_frame_tick, win, NULL);
    }
}

static void nui_plat_win_close(NuiWindow *win) {
    if (win && win->plat_win && g_gtk.gtk_window_close) {
        g_gtk.gtk_window_close(win->plat_win);
    }
}

static void nui_plat_win_sync_natives(NuiWindow *win) {
    if (win && win->root && win->plat_view) {
        int has_native = 0;
        nui_gtk_sync_natives_rec(win, win->root, g_gtk_in_size_allocate, &has_native);
        if (has_native && !g_gtk_in_size_allocate && g_gtk.gtk_widget_queue_allocate) {
            g_gtk.gtk_widget_queue_allocate(win->plat_view);
        }
    }
}

static void nui_plat_destroy_native(NuiWindow *win, NuiElem *el) {
    (void)win;
    if (el && el->native_widget && g_gtk.gtk_widget_unparent) {
        g_gtk.gtk_widget_unparent(el->native_widget);
    }
}

static void nui_plat_measure_text(NuiWindow *win, const char *text, double font_size, int weight, int mono, double max_w, double *out_w, double *out_h) {
    if (!win || !win->plat_view || !g_gtk.ok || !g_gtk.gtk_widget_create_pango_layout) return;
    void *pl = nui_gtk_make_pango_layout(win->plat_view, text, font_size, weight, mono, max_w, NUI_TEXT_LEFT, 0);
    if (!pl) return;
    int pw = 0, ph = 0;
    g_gtk.pango_layout_get_pixel_size(pl, &pw, &ph);
    g_gtk.g_object_unref(pl);
    if (out_w) *out_w = (double)pw + 1.0;
    if (out_h) *out_h = (double)ph + 1.0;
}

static void nui_plat_webview_cmd(NuiWindow *win, NuiElem *el, int cmd, const char *a, const char *b) {
    (void)win;
    if (!el || !el->native_widget || !g_gtk.webkit_ok) return;
    if (cmd == NUI_WV_LOAD_URL && g_gtk.webkit_web_view_load_uri) g_gtk.webkit_web_view_load_uri(el->native_widget, a);
    else if (cmd == NUI_WV_LOAD_HTML && g_gtk.webkit_web_view_load_html) g_gtk.webkit_web_view_load_html(el->native_widget, a, b && b[0] ? b : "https://grace.local/");
    else if (cmd == NUI_WV_EVAL_JS && g_gtk.webkit_web_view_evaluate_javascript) g_gtk.webkit_web_view_evaluate_javascript(el->native_widget, a, -1, NULL, NULL, NULL, NULL, NULL);
    else if (cmd == NUI_WV_GO_BACK && g_gtk.webkit_web_view_go_back) g_gtk.webkit_web_view_go_back(el->native_widget);
    else if (cmd == NUI_WV_GO_FORWARD && g_gtk.webkit_web_view_go_forward) g_gtk.webkit_web_view_go_forward(el->native_widget);
    else if (cmd == NUI_WV_RELOAD && g_gtk.webkit_web_view_reload) g_gtk.webkit_web_view_reload(el->native_widget);
}

static void nui_gtk_file_dialog_cb(void *source, void *res, void *user_data) {
    NuiGtkAsyncStr *st = (NuiGtkAsyncStr *)user_data;
    void *gfile = NULL;
    if (st->done == -1 && g_gtk.gtk_file_dialog_save_finish) gfile = g_gtk.gtk_file_dialog_save_finish(source, res, NULL);
    else if (g_gtk.gtk_file_dialog_open_finish) gfile = g_gtk.gtk_file_dialog_open_finish(source, res, NULL);
    if (gfile && g_gtk.g_file_get_path) {
        char *p = g_gtk.g_file_get_path(gfile);
        st->val = nui_strdup(p);
        if (p && g_gtk.g_free) g_gtk.g_free(p);
        g_gtk.g_object_unref(gfile);
    }
    st->done = 1;
}

static char *nui_plat_file_dialog(NuiWindow *win, int save_mode, const char *title, const char *arg) {
    if (!win || !g_gtk.ok || !g_gtk.gtk_file_dialog_new || !g_gtk.g_main_context_default) return nui_strdup("");
    void *dlg = g_gtk.gtk_file_dialog_new();
    if (g_gtk.gtk_file_dialog_set_title) g_gtk.gtk_file_dialog_set_title(dlg, title);
    if (save_mode && arg && arg[0] && g_gtk.gtk_file_dialog_set_initial_name) {
        g_gtk.gtk_file_dialog_set_initial_name(dlg, arg);
    }
    NuiGtkAsyncStr st = { save_mode ? -1 : 0, NULL };
    if (save_mode && g_gtk.gtk_file_dialog_save) {
        g_gtk.gtk_file_dialog_save(dlg, win->plat_win, NULL, nui_gtk_file_dialog_cb, &st);
    } else if (g_gtk.gtk_file_dialog_open) {
        g_gtk.gtk_file_dialog_open(dlg, win->plat_win, NULL, nui_gtk_file_dialog_cb, &st);
    } else {
        g_gtk.g_object_unref(dlg);
        return nui_strdup("");
    }
    void *ctx = g_gtk.g_main_context_default();
    while (st.done != 1) g_gtk.g_main_context_iteration(ctx, 1);
    g_gtk.g_object_unref(dlg);
    return st.val ? st.val : nui_strdup("");
}

static int nui_plat_win_screenshot(NuiWindow *win, const char *path) {
    if (!win || !win->plat_view || !g_gtk.ok || !g_gtk.gtk_snapshot_new ||
        !g_gtk.gtk_snapshot_free_to_node || !g_gtk.gtk_widget_get_native ||
        !g_gtk.gtk_native_get_renderer || !g_gtk.gsk_renderer_render_texture ||
        !g_gtk.gdk_texture_save_to_png) return 0;

    void *native = g_gtk.gtk_widget_get_native(win->plat_view);
    if (!native) return 0;
    void *renderer = g_gtk.gtk_native_get_renderer(native);
    if (!renderer) return 0;

    int w = g_gtk.gtk_widget_get_width(win->plat_view);
    int h = g_gtk.gtk_widget_get_height(win->plat_view);
    if (w <= 0) w = (int)win->width;
    if (h <= 0) h = (int)win->height;
    win->width = w;
    win->height = h;
    nui_win_prepare_frame(win);

    void *snap = g_gtk.gtk_snapshot_new();
    if (win->root) nui_gtk_snapshot_elem(win, win->plat_view, win->root, snap);
    void *node = g_gtk.gtk_snapshot_free_to_node(snap);
    if (!node) return 0;

    NuiGskRect vp = { { 0.0f, 0.0f }, { (float)w, (float)h } };
    void *tex = g_gtk.gsk_renderer_render_texture(renderer, node, &vp);
    g_gtk.gsk_render_node_unref(node);
    if (!tex) return 0;

    NuiGBool ok = g_gtk.gdk_texture_save_to_png(tex, path);
    g_gtk.g_object_unref(tex);
    return ok ? 1 : 0;
}

static void nui_plat_schedule_timer(NuiApp *app, NuiTimer *t) {
    (void)app;
    if (!t || !g_gtk.g_timeout_add) return;
    NuiGUint sid = g_gtk.g_timeout_add((NuiGUint)t->interval_ms, nui_gtk_timer_cb, t);
    t->plat_handle = (void *)(uintptr_t)sid;
}

static void nui_plat_cancel_timer(NuiApp *app, NuiTimer *t) {
    (void)app;
    if (!t || !t->plat_handle || !g_gtk.g_source_remove) return;
    g_gtk.g_source_remove((NuiGUint)(uintptr_t)t->plat_handle);
    t->plat_handle = NULL;
}

#endif /* __linux__ */
