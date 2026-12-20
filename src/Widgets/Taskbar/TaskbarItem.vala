/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * TaskbarItem: Single application launcher and window controller in Wingpanel
 */

namespace Wingpanel.Widgets {

public class TaskbarItem : Gtk.Button {
    public string app_id { get; construct; }
    public GLib.DesktopAppInfo? app_info { get; private set; default = null; }
    public string app_name { get; private set; default = ""; }

    private Gtk.Box indicator_area;
    private uint indicator_tick_id = 0;
    private int64 indicator_anim_start = 0;
    private const int64 INDICATOR_ANIM_DURATION_US = 200000;
    private const int64 NOTE_MORPH_DURATION_US = 340000;
    private double cur_pill_h = 4.4;
    private double start_pill_h = 4.4;
    private double target_pill_h = 4.4;
    private double cur_dot1_alpha = 0.0;
    private double start_dot1_alpha = 0.0;
    private double target_dot1_alpha = 0.0;
    private double cur_dot2_alpha = 0.0;
    private double start_dot2_alpha = 0.0;
    private double target_dot2_alpha = 0.0;
    private double cur_note_alpha = 0.0;
    private double start_note_alpha = 0.0;
    private double target_note_alpha = 0.0;
    private double cur_badge_alpha = 0.0;
    private double start_badge_alpha = 0.0;
    private double target_badge_alpha = 0.0;
    private bool last_rendered_media_playing = false;
    private int64 last_rendered_notif_count = 0;
    private int64 active_badge_count = 0;
    private ulong mpris_changed_id = 0;
    private Gdk.RGBA icon_dark_rgba = { 1.0, 1.0, 1.0, 1.0 };
    private Gdk.RGBA icon_light_rgba = { 0.0, 0.0, 0.0, 0.85 };
    private bool has_icon_rgba = false;
    private Gtk.Image icon_image;
    private Gtk.Overlay icon_overlay;
    private Gtk.Label badge_label;
    private Gtk.ProgressBar progress_bar;
    private Gtk.Label title_label;
    private Gtk.Box inner_box;

    public bool is_running { get; private set; default = false; }
    public bool is_focused { get; private set; default = false; }
    public int window_count { get; private set; default = 0; }
    public int workspace_index { get; construct set; default = -1; }
    public bool is_pinned { get; construct set; default = false; }
    public bool is_auxiliary { get; construct set; default = false; }
    public bool is_tray_item { get; construct set; default = false; }
    public uint64 auxiliary_uid { get; construct set; default = 0; }
    private string auxiliary_title = "";

    public signal void item_activated ();
    public signal void pointer_drag_started (TaskbarItem item, double root_x, double root_y);
    public signal void pointer_drag_motion (TaskbarItem item, double root_x, double root_y);
    public signal void pointer_drag_ended (TaskbarItem item, double root_x, double root_y);

    private double press_start_x = 0;
    private double press_start_y = 0;
    private bool potential_drag = false;
    private bool is_dragging = false;

    private int64 optimistic_focus_until = 0;
    private int64 optimistic_unfocus_until = 0;
    private uint optimistic_timeout_id = 0;

    private int64 last_click_monotonic = 0;
    public bool is_launching { get; private set; default = false; }
    private uint launch_pulse_timeout_id = 0;
    private uint launch_timeout_id = 0;
    private double launch_anim_phase = 0.0;

    private bool last_rendered_running = false;
    private bool last_rendered_focused = false;
    private int last_rendered_count = -1;
    private Gtk.Menu? active_context_menu = null;

    ~TaskbarItem () {
        if (active_context_menu != null) {
            if (active_context_menu.get_attach_widget () != null) {
                active_context_menu.detach ();
            }
            active_context_menu = null;
        }
        if (optimistic_timeout_id != 0) {
            GLib.Source.remove (optimistic_timeout_id);
            optimistic_timeout_id = 0;
        }
        if (launch_pulse_timeout_id != 0) {
            GLib.Source.remove (launch_pulse_timeout_id);
            launch_pulse_timeout_id = 0;
        }
        if (launch_timeout_id != 0) {
            GLib.Source.remove (launch_timeout_id);
            launch_timeout_id = 0;
        }
        if (indicator_tick_id != 0 && indicator_area != null) {
            indicator_area.remove_tick_callback (indicator_tick_id);
            indicator_tick_id = 0;
        }
        if (mpris_changed_id != 0) {
            TrayDbusServices.get_default ().disconnect (mpris_changed_id);
            mpris_changed_id = 0;
        }
    }

    public void set_launching (bool launching) {
        if (is_launching == launching) return;
        is_launching = launching;

        var ctx = get_style_context ();
        if (launching) {
            ctx.add_class ("launching");
            launch_anim_phase = 0.0;
            if (launch_pulse_timeout_id == 0) {
                launch_pulse_timeout_id = GLib.Timeout.add (30, () => {
                    launch_anim_phase += 0.14;
                    // Smooth pulsating wave between 0.35 and 1.0 opacity
                    double val = 0.675 + 0.325 * Math.sin (launch_anim_phase);
                    icon_image.opacity = val;
                    return true;
                });
            }
            if (launch_timeout_id != 0) {
                GLib.Source.remove (launch_timeout_id);
            }
            // Auto-timeout after 12 seconds in case application fails to create window
            launch_timeout_id = GLib.Timeout.add_seconds (12, () => {
                launch_timeout_id = 0;
                set_launching (false);
                return false;
            });
        } else {
            ctx.remove_class ("launching");
            if (launch_pulse_timeout_id != 0) {
                GLib.Source.remove (launch_pulse_timeout_id);
                launch_pulse_timeout_id = 0;
            }
            if (launch_timeout_id != 0) {
                GLib.Source.remove (launch_timeout_id);
                launch_timeout_id = 0;
            }
            icon_image.opacity = 1.0;
        }
        queue_draw ();
    }

    public void set_optimistic_focused (bool focused) {
        int64 now = GLib.get_monotonic_time ();
        if (focused) {
            optimistic_focus_until = now + (800 * 1000);
            optimistic_unfocus_until = 0;
        } else {
            optimistic_unfocus_until = now + (800 * 1000);
            optimistic_focus_until = 0;
        }

        if (optimistic_timeout_id != 0) {
            GLib.Source.remove (optimistic_timeout_id);
            optimistic_timeout_id = 0;
        }
        optimistic_timeout_id = GLib.Timeout.add (850, () => {
            optimistic_timeout_id = 0;
            optimistic_focus_until = 0;
            optimistic_unfocus_until = 0;
            var gala_inst = GalaIntegration.get_default ();
            update_state (gala_inst.get_windows_for_app (app_id));
            return false;
        });

        if (is_focused == focused) return;
        is_focused = focused;
        var ctx = get_style_context ();
        if (is_focused) {
            ctx.add_class ("focused");
        } else {
            ctx.remove_class ("focused");
        }
        update_focus_tint ();
        update_indicators ();
        queue_draw ();
    }

    private GLib.Settings? interface_settings = null;
    private const int ICON_SIZE = 20;
    private string indicator_color_mode = "";
    private string? cached_dominant_color = null;
    private Gtk.CssProvider? focus_tint_provider = null;
    private string last_focus_tint_css = "";

    private static Gee.HashMap<string, GLib.DesktopAppInfo>? app_info_cache = null;
    private static Gee.HashSet<string>? app_info_miss_cache = null;
    private static GLib.AppInfoMonitor? app_info_monitor = null;

    public static GLib.DesktopAppInfo? find_app_info (string raw_id) {
        if (raw_id.length == 0 || raw_id.has_prefix ("window:")) {
            return null;
        }

        if (app_info_cache == null) {
            app_info_cache = new Gee.HashMap<string, GLib.DesktopAppInfo> ();
            app_info_miss_cache = new Gee.HashSet<string> ();
            app_info_monitor = GLib.AppInfoMonitor.get ();
            app_info_monitor.changed.connect (() => {
                app_info_cache.clear ();
                app_info_miss_cache.clear ();
            });
        }

        if (app_info_cache.has_key (raw_id)) {
            return app_info_cache[raw_id];
        }
        if (app_info_miss_cache.contains (raw_id)) {
            return null;
        }

        var resolved = find_app_info_uncached (raw_id);
        if (resolved != null) {
            app_info_cache[raw_id] = resolved;
        } else {
            app_info_miss_cache.add (raw_id);
        }
        return resolved;
    }

    private static GLib.DesktopAppInfo? find_app_info_uncached (string raw_id) {

        // 1. Exact match
        var info = new GLib.DesktopAppInfo (raw_id);
        if (info != null && info.should_show ()) return info;
        var fallback_info = info;

        // 2. Exact match with .desktop appended
        info = new GLib.DesktopAppInfo (raw_id + ".desktop");
        if (info != null && info.should_show ()) return info;
        if (fallback_info == null) fallback_info = info;

        // 3. If ends with .desktop, try stripping it
        if (raw_id.has_suffix (".desktop")) {
            string stripped = raw_id.substring (0, raw_id.length - 8);
            info = new GLib.DesktopAppInfo (stripped);
            if (info != null && info.should_show ()) return info;
            if (fallback_info == null) fallback_info = info;
        }

        // 3b. If ends with .floating, try stripping it
        if (raw_id.has_suffix (".floating")) {
            string stripped = raw_id.substring (0, raw_id.length - 9);
            info = new GLib.DesktopAppInfo (stripped + ".desktop");
            if (info != null && info.should_show ()) return info;
            if (fallback_info == null) fallback_info = info;
            info = new GLib.DesktopAppInfo (stripped);
            if (info != null && info.should_show ()) return info;
            if (fallback_info == null) fallback_info = info;
        }

        string needle = raw_id;
        if (needle.has_suffix (".desktop")) {
            needle = needle.substring (0, needle.length - 8);
        }
        if (needle.has_suffix (".floating")) {
            needle = needle.substring (0, needle.length - 9);
        }
        string needle_lower = needle.down ();

        var all_apps = GLib.AppInfo.get_all ();

        // 4. Match StartupWMClass (exact)
        foreach (var app in all_apps) {
            var d_app = app as GLib.DesktopAppInfo;
            if (d_app == null) continue;

            string? wmclass = d_app.get_startup_wm_class ();
            if (wmclass != null && wmclass.length > 0) {
                if (wmclass.ascii_casecmp (needle) == 0 || wmclass.ascii_casecmp (raw_id) == 0) {
                    if (d_app.should_show ()) return d_app;
                    if (fallback_info == null) fallback_info = d_app;
                }
            }
        }

        // 5. Match Desktop ID base
        foreach (var app in all_apps) {
            var d_app = app as GLib.DesktopAppInfo;
            if (d_app == null) continue;

            string did = d_app.get_id ();
            string did_base = did.has_suffix (".desktop") ? did.substring (0, did.length - 8) : did;

            if (did_base.ascii_casecmp (needle) == 0 ||
                did.ascii_casecmp (raw_id) == 0 ||
                did.ascii_casecmp (raw_id + ".desktop") == 0) {
                if (d_app.should_show ()) return d_app;
                if (fallback_info == null) fallback_info = d_app;
            }
        }

        // 6. Match executable basename
        foreach (var app in all_apps) {
            var d_app = app as GLib.DesktopAppInfo;
            if (d_app == null) continue;

            string? exec = d_app.get_executable ();
            if (exec != null && exec.length > 0) {
                string basename = GLib.Path.get_basename (exec);
                if (basename.ascii_casecmp (needle) == 0 || basename.ascii_casecmp (raw_id) == 0) {
                    if (d_app.should_show ()) return d_app;
                    if (fallback_info == null) fallback_info = d_app;
                }
            }
        }

        // 7. Substring matching
        foreach (var app in all_apps) {
            var d_app = app as GLib.DesktopAppInfo;
            if (d_app == null) continue;

            string did = d_app.get_id ().down ();
            string did_base = did.has_suffix (".desktop") ? did.substring (0, did.length - 8) : did;
            if (did.contains (needle_lower) || needle_lower.contains (did) ||
                did_base.contains (needle_lower) || needle_lower.contains (did_base)) {
                if (d_app.should_show ()) return d_app;
                if (fallback_info == null) fallback_info = d_app;
            }
        }

        return fallback_info;
    }

    public TaskbarItem (string app_id, int ws_index = -1, bool pinned = false, bool is_tray = false) {
        Object (app_id: app_id, workspace_index: ws_index, is_pinned: pinned, is_auxiliary: false, is_tray_item: is_tray);
    }

    public TaskbarItem.for_auxiliary (string app_id, int ws_index, uint64 uid) {
        Object (app_id: app_id, workspace_index: ws_index, is_pinned: false, is_auxiliary: true, auxiliary_uid: uid);
    }

    public void set_auxiliary_title (string title) {
        auxiliary_title = title;
    }

    construct {
        relief = Gtk.ReliefStyle.NONE;
        can_focus = false;
        valign = Gtk.Align.CENTER;
        hexpand = false;
        vexpand = false;
        add_events (Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.BUTTON_RELEASE_MASK | Gdk.EventMask.POINTER_MOTION_MASK);

        var ctx = get_style_context ();
        ctx.add_class ("flat");
        ctx.add_class ("taskbar-item");
        if (is_tray_item) {
            ctx.add_class ("tray-item");
            ctx.add_class ("unlaunched");
            ctx.add_class ("icon-only");
            set_size_request (28, 28);
        }
        ctx.add_class ("launcher");
        if (is_auxiliary) {
            ctx.add_class ("auxiliary");
        }

        app_info = find_app_info (app_id);
        if (app_info != null) {
            app_name = app_info.get_name ();
        } else {
            app_name = app_id;
            if (app_name.has_suffix (".desktop")) {
                app_name = app_name.substring (0, app_name.length - 8);
            }
        }

        set_tooltip_text (app_name);

        inner_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 3) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
            hexpand = false,
            vexpand = false
        };
        inner_box.get_style_context ().add_class ("taskbar-inner-box");

        // Fixed-size Cairo indicator strictly on the LEFT of the icon (no-window Gtk.Box so clicks never get swallowed)
        indicator_area = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            width_request = 11,
            height_request = 18,
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
            hexpand = false,
            vexpand = false,
            app_paintable = true,
            no_show_all = true
        };
        indicator_area.draw.connect (draw_indicator);

        int default_icon_size = is_tray_item ? 16 : ICON_SIZE;
        icon_image = new Gtk.Image () {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
            hexpand = false,
            vexpand = false,
            pixel_size = default_icon_size
        };
        icon_image.get_style_context ().add_class ("taskbar-icon");

        focus_tint_provider = new Gtk.CssProvider ();
        get_style_context ().add_provider (focus_tint_provider, Gtk.STYLE_PROVIDER_PRIORITY_USER + 1);
        style_updated.connect (() => {
            update_focus_tint ();
        });

        title_label = new Gtk.Label ("") {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.START,
            yalign = 0.5f,
            margin_start = 2,
            ellipsize = Pango.EllipsizeMode.END,
            no_show_all = true
        };
        title_label.get_style_context ().add_class ("taskbar-title");

        try {
            interface_settings = new GLib.Settings ("org.gnome.desktop.interface");
            interface_settings.changed["icon-theme"].connect (() => {
                update_icon ();
            });
        } catch (Error e) {
            warning ("Could not connect to interface settings: %s", e.message);
        }

        notify["scale-factor"].connect (() => {
            update_icon ();
        });

        icon_image.opacity = 1.0;
        update_icon ();

        mpris_changed_id = TrayDbusServices.get_default ().mpris_changed.connect (() => {
            update_indicators ();
        });

        inner_box.add (indicator_area);

        icon_overlay = new Gtk.Overlay () {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
            hexpand = false,
            vexpand = false
        };
        icon_overlay.add (icon_image);

        badge_label = new Gtk.Label ("") {
            halign = Gtk.Align.END,
            valign = Gtk.Align.START,
            no_show_all = true
        };
        badge_label.get_style_context ().add_class ("taskbar-badge");
        try {
            var bcss = new Gtk.CssProvider ();
            bcss.load_from_data ("""
                .taskbar-badge {
                    background-color: #e01b24;
                    color: #ffffff;
                    font-size: 8px;
                    font-weight: 700;
                    border-radius: 999px;
                    min-width: 11px;
                    min-height: 11px;
                    padding: 0 3px;
                    border: 1px solid alpha(#000000, 0.25);
                }
                .taskbar-badge-dot {
                    min-width: 7px;
                    min-height: 7px;
                    padding: 0;
                }
                .taskbar-progress trough,
                .taskbar-progress progress {
                    min-height: 2px;
                    border-radius: 1px;
                }
            """);
            badge_label.get_style_context ().add_provider (bcss, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        } catch (Error e) {}
        icon_overlay.add_overlay (badge_label);

        progress_bar = new Gtk.ProgressBar () {
            halign = Gtk.Align.FILL,
            valign = Gtk.Align.END,
            no_show_all = true
        };
        progress_bar.get_style_context ().add_class ("taskbar-progress");
        icon_overlay.add_overlay (progress_bar);

        inner_box.pack_start (icon_overlay, false, false, 0);
        inner_box.add (title_label);
        add (inner_box);

        inner_box.show ();
        icon_overlay.show ();
        icon_image.show ();

        clicked.connect (() => {
            handle_click (0);
        });
    }

    private void update_icon () {
        int icon_size = is_tray_item ? 16 : ICON_SIZE;
        string user_theme = "Reversal-dark";
        if (interface_settings != null) {
            user_theme = interface_settings.get_string ("icon-theme");
        }

        var custom_theme = new Gtk.IconTheme ();
        string[] paths;
        Gtk.IconTheme.get_default ().get_search_path (out paths);
        custom_theme.set_search_path (paths);
        if (user_theme != null && user_theme.length > 0) {
            custom_theme.set_custom_theme (user_theme);
        }

        var default_theme = Gtk.IconTheme.get_default ();

        int scale = get_scale_factor ();
        if (scale < 1) {
            scale = 1;
        }

        bool icon_loaded = false;

        // 1. Try from app_info.get_icon()
        if (app_info != null) {
            var gicon = app_info.get_icon ();
            if (gicon != null) {
                var info = custom_theme.lookup_by_gicon_for_scale (gicon, icon_size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                if (info == null) {
                    info = default_theme.lookup_by_gicon_for_scale (gicon, icon_size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                }

                if (info != null) {
                    try {
                        var surface = info.load_surface (get_window ());
                        if (surface != null) {
                            icon_image.set_from_surface (surface);
                            icon_loaded = true;
                        }
                    } catch (Error e) {}
                    if (!icon_loaded) {
                        try {
                            var pb = info.load_icon ();
                            icon_image.set_from_pixbuf (pb);
                            icon_loaded = true;
                        } catch (Error e) {}
                    }
                }
            }
        }

        // 2. Try icon name candidates
        if (!icon_loaded) {
            var candidates = new Gee.ArrayList<string> ();

            if (app_info != null) {
                string? raw_icon = app_info.get_string ("Icon");
                if (raw_icon != null && raw_icon.length > 0 && !candidates.contains (raw_icon)) {
                    candidates.add (raw_icon);
                }
            }

            string clean_id = app_id;
            if (clean_id.has_suffix (".desktop")) {
                clean_id = clean_id.substring (0, clean_id.length - 8);
            }
            if (!candidates.contains (clean_id)) {
                candidates.add (clean_id);
            }
            if (!candidates.contains (app_id)) {
                candidates.add (app_id);
            }

            foreach (var cand in candidates) {
                if (cand.has_prefix ("/")) {
                    try {
                        var pb = new Gdk.Pixbuf.from_file_at_scale (cand, icon_size * scale, icon_size * scale, true);
                        icon_image.set_from_pixbuf (pb);
                        icon_loaded = true;
                        break;
                    } catch (Error e) {}
                }

                Gtk.IconInfo? info = custom_theme.lookup_icon_for_scale (cand, icon_size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                if (info == null) {
                    info = default_theme.lookup_icon_for_scale (cand, icon_size, scale, Gtk.IconLookupFlags.FORCE_SIZE);
                }

                if (info != null) {
                    try {
                        var surface = info.load_surface (get_window ());
                        if (surface != null) {
                            icon_image.set_from_surface (surface);
                            icon_loaded = true;
                            break;
                        }
                    } catch (Error e) {}
                    if (!icon_loaded) {
                        try {
                            var pb = info.load_icon ();
                            icon_image.set_from_pixbuf (pb);
                            icon_loaded = true;
                            break;
                        } catch (Error e) {}
                    }
                }

                if (!icon_loaded && default_theme.has_icon (cand)) {
                    icon_image.set_from_icon_name (cand, Gtk.IconSize.BUTTON);
                    icon_loaded = true;
                    break;
                }
            }
        }

        if (!icon_loaded) {
            icon_image.set_from_icon_name ("application-x-executable", Gtk.IconSize.BUTTON);
        }

        icon_image.pixel_size = icon_size;
        cached_dominant_color = null;
        apply_indicator_color ();
    }

    public void update_state (Gee.ArrayList<TaskbarWindow> app_windows) {
        var dbus_services = TrayDbusServices.get_default ();
        var sni = dbus_services.find_sni_for_app (app_id);
        var badge = dbus_services.get_badge_for_app (app_id);

        window_count = app_windows.size;
        is_running = (window_count > 0);
        if (is_tray_item && window_count == 0 && sni != null) {
            // Minimized to tray behaves & looks identically to minimized window
            window_count = 1;
            is_running = true;
        }

        // Badge/progress overlays temporarily hidden until dedicated design pass
        badge_label.hide ();
        progress_bar.hide ();

        if (is_running && is_launching) {
            set_launching (false);
        }

        bool confirmed_focused = false;
        bool any_visible_on_ws = false;
        var gala = GalaIntegration.get_default ();
        int cur_ws = gala.active_workspace_index;

        foreach (var win in app_windows) {
            bool on_cur_ws = (win.on_all_workspaces || win.workspace_index == cur_ws);
            if (!win.is_hidden && on_cur_ws) {
                any_visible_on_ws = true;
            }
            if (win.has_focus && !win.is_hidden && on_cur_ws) {
                confirmed_focused = true;
            }
        }

        int64 now = GLib.get_monotonic_time ();
        bool focused = confirmed_focused;

        if (optimistic_unfocus_until > 0) {
            if (now < optimistic_unfocus_until) {
                // User explicitly switched away from this app; suppress stale focus
                focused = false;
            } else {
                optimistic_unfocus_until = 0;
            }
        }

        if (optimistic_focus_until > 0) {
            if (now < optimistic_focus_until) {
                // User explicitly clicked this app to focus it; retain focus during workspace switch / unminimize
                focused = true;
            } else {
                optimistic_focus_until = 0;
            }
        }

        if (confirmed_focused && optimistic_unfocus_until == 0) {
            optimistic_focus_until = 0;
            if (optimistic_timeout_id != 0) {
                GLib.Source.remove (optimistic_timeout_id);
                optimistic_timeout_id = 0;
            }
        } else if (!confirmed_focused && optimistic_focus_until == 0) {
            optimistic_unfocus_until = 0;
            if (optimistic_timeout_id != 0) {
                GLib.Source.remove (optimistic_timeout_id);
                optimistic_timeout_id = 0;
            }
        }

        is_focused = focused;

        var ctx = get_style_context ();

        if (is_auxiliary) {
            hexpand = false;
            vexpand = false;
            valign = Gtk.Align.CENTER;
            set_size_request (28, 28);
            inner_box.set_size_request (20, 20);
            title_label.hide ();
            indicator_area.hide ();
            ctx.remove_class ("unlaunched");
            ctx.add_class ("running");
            ctx.add_class ("auxiliary");
            ctx.add_class ("icon-only");
            if (is_focused) {
                ctx.add_class ("focused");
            } else {
                ctx.remove_class ("focused");
            }
            inner_box.set_child_packing (icon_overlay, false, false, 0, Gtk.PackType.START);
            icon_image.hexpand = false;
            icon_image.vexpand = false;
            icon_image.halign = Gtk.Align.CENTER;
            icon_image.valign = Gtk.Align.CENTER;
            string tip_name = auxiliary_title.length > 0 ? "%s (%s)".printf (app_name, auxiliary_title) : "%s (%s)".printf (app_name, _("Картинка в картинке"));
            set_tooltip_text (tip_name);
            return;
        }

        if (is_tray_item) {
            hexpand = false;
            vexpand = false;
            valign = Gtk.Align.CENTER;
            title_label.hide ();
            ctx.add_class ("tray-item");
            ctx.add_class ("icon-only");
            inner_box.spacing = 2;
            if (is_running) {
                ctx.add_class ("running");
                ctx.remove_class ("unlaunched");
                set_size_request (-1, 26);
                inner_box.set_size_request (-1, 26);
            } else {
                ctx.remove_class ("running");
                ctx.add_class ("unlaunched");
                set_size_request (26, 26);
                inner_box.set_size_request (16, 16);
            }
            if (is_focused) {
                ctx.add_class ("focused");
            } else {
                ctx.remove_class ("focused");
            }
            inner_box.set_child_packing (icon_overlay, false, false, 0, Gtk.PackType.START);
            icon_image.hexpand = false;
            icon_image.vexpand = false;
            icon_image.halign = Gtk.Align.CENTER;
            icon_image.valign = Gtk.Align.CENTER;
            if (sni != null && sni.tooltip_text.length > 0) {
                set_tooltip_text (sni.tooltip_text);
            } else if (window_count > 1) {
                set_tooltip_text ("%s (%d)".printf (app_name, window_count));
            } else {
                set_tooltip_text (app_name);
            }
            update_indicators ();
            return;
        }

        if (is_pinned) {
            hexpand = false;
            vexpand = false;
            valign = Gtk.Align.CENTER;
            set_size_request (28, 28);
            inner_box.set_size_request (20, 20);
            title_label.hide ();
            indicator_area.hide ();
            ctx.add_class ("pinned");
            ctx.add_class ("icon-only");
            if (is_running) {
                ctx.remove_class ("unlaunched");
                ctx.add_class ("running");
            } else {
                ctx.remove_class ("running");
                ctx.add_class ("unlaunched");
            }
            ctx.remove_class ("focused");
            inner_box.set_child_packing (icon_overlay, false, false, 0, Gtk.PackType.START);
            icon_image.hexpand = false;
            icon_image.vexpand = false;
            icon_image.halign = Gtk.Align.CENTER;
            icon_image.valign = Gtk.Align.CENTER;
            set_tooltip_text (app_name);
            return;
        }

        if (is_running) {
            ctx.remove_class ("unlaunched");
            ctx.remove_class ("icon-only");
            ctx.add_class ("running");
            valign = Gtk.Align.CENTER;
            set_size_request (-1, 28);
            inner_box.set_size_request (-1, 28);
            inner_box.set_child_packing (icon_overlay, false, false, 0, Gtk.PackType.START);
            icon_image.hexpand = false;
            icon_image.vexpand = false;
            icon_image.halign = Gtk.Align.CENTER;
            icon_image.valign = Gtk.Align.CENTER;
            // Running: show title label with max 11 unicode chars + "..."
            string display_name = app_name;
            if (display_name.char_count () > 11) {
                int byte_idx = display_name.index_of_nth_char (11);
                display_name = display_name.substring (0, byte_idx) + "...";
            }
            title_label.set_text (display_name);
            title_label.show ();
        } else {
            ctx.remove_class ("running");
            ctx.add_class ("unlaunched");
            ctx.add_class ("icon-only");
            hexpand = false;
            vexpand = false;
            valign = Gtk.Align.CENTER;
            set_size_request (28, 28);
            inner_box.set_size_request (20, 20);
            title_label.hide ();
            indicator_area.hide ();
            inner_box.set_child_packing (icon_overlay, false, false, 0, Gtk.PackType.START);
            icon_image.hexpand = false;
            icon_image.vexpand = false;
            icon_image.halign = Gtk.Align.CENTER;
            icon_image.valign = Gtk.Align.CENTER;
        }

        if (is_focused) {
            ctx.add_class ("focused");
        } else {
            ctx.remove_class ("focused");
        }

        update_indicators ();

        if (window_count > 1) {
            set_tooltip_text ("%s (%d)".printf (app_name, window_count));
        } else {
            set_tooltip_text (app_name);
        }
    }

    private void update_indicators () {
        if (!is_running || indicator_color_mode == "none" || indicator_color_mode == "hidden") {
            if (indicator_tick_id != 0) {
                indicator_area.remove_tick_callback (indicator_tick_id);
                indicator_tick_id = 0;
            }
            indicator_area.hide ();
            indicator_area.width_request = 11;
            cur_pill_h = 4.4;
            cur_dot1_alpha = 0.0;
            cur_dot2_alpha = 0.0;
            cur_note_alpha = 0.0;
            cur_badge_alpha = 0.0;
            last_rendered_running = false;
            last_rendered_focused = false;
            last_rendered_count = 0;
            last_rendered_media_playing = false;
            last_rendered_notif_count = 0;
            active_badge_count = 0;
            return;
        }

        var dbus_services = TrayDbusServices.get_default ();
        bool is_media_playing = !is_focused && dbus_services.is_app_playing_media (app_id);
        var badge_info = (!is_focused && !is_media_playing) ? dbus_services.get_badge_for_app (app_id) : null;
        int64 new_notif_count = (badge_info != null && badge_info.count_visible && badge_info.count > 0)
            ? badge_info.count
            : 0;
        bool is_notif_active = (new_notif_count > 0);

        if (last_rendered_running == is_running &&
            last_rendered_focused == is_focused &&
            last_rendered_count == window_count &&
            last_rendered_media_playing == is_media_playing &&
            last_rendered_notif_count == new_notif_count) {
            return;
        }

        bool was_running = last_rendered_running;
        last_rendered_running = is_running;
        last_rendered_focused = is_focused;
        last_rendered_count = window_count;
        last_rendered_media_playing = is_media_playing;
        last_rendered_notif_count = new_notif_count;

        if (is_notif_active) {
            active_badge_count = new_notif_count;
            indicator_area.width_request = compute_badge_slot_width (active_badge_count);
        } else if (!was_running || cur_badge_alpha <= 0.01) {
            active_badge_count = 0;
            indicator_area.width_request = 11;
        }

        double new_note_alpha = is_media_playing ? 1.0 : 0.0;
        double new_badge_alpha = is_notif_active ? 1.0 : 0.0;
        double new_pill_h = is_notif_active
            ? 10.0
            : (is_media_playing ? 9.0 : (is_focused ? ((window_count > 1) ? 9.0 : 10.5) : 4.4));
        double new_dot1_alpha = (!is_media_playing && !is_notif_active && window_count > 1) ? 1.0 : 0.0;
        double new_dot2_alpha = (!is_media_playing && !is_notif_active && !is_focused && window_count >= 3) ? 1.0 : 0.0;

        indicator_area.show ();

        if (!was_running) {
            if (indicator_tick_id != 0) {
                indicator_area.remove_tick_callback (indicator_tick_id);
                indicator_tick_id = 0;
            }
            cur_pill_h = target_pill_h = start_pill_h = new_pill_h;
            cur_dot1_alpha = target_dot1_alpha = start_dot1_alpha = new_dot1_alpha;
            cur_dot2_alpha = target_dot2_alpha = start_dot2_alpha = new_dot2_alpha;
            cur_note_alpha = target_note_alpha = start_note_alpha = new_note_alpha;
            cur_badge_alpha = target_badge_alpha = start_badge_alpha = new_badge_alpha;
            indicator_area.queue_draw ();
            return;
        }

        start_pill_h = cur_pill_h;
        target_pill_h = new_pill_h;
        start_dot1_alpha = cur_dot1_alpha;
        target_dot1_alpha = new_dot1_alpha;
        start_dot2_alpha = cur_dot2_alpha;
        target_dot2_alpha = new_dot2_alpha;
        start_note_alpha = cur_note_alpha;
        target_note_alpha = new_note_alpha;
        start_badge_alpha = cur_badge_alpha;
        target_badge_alpha = new_badge_alpha;
        indicator_anim_start = 0;

        if (indicator_tick_id == 0) {
            indicator_tick_id = indicator_area.add_tick_callback (on_indicator_tick);
        }
    }

    private bool on_indicator_tick (Gtk.Widget widget, Gdk.FrameClock clock) {
        int64 now = clock.get_frame_time ();
        if (indicator_anim_start == 0) {
            indicator_anim_start = now;
        }

        bool is_morph = (start_note_alpha != target_note_alpha) || (start_badge_alpha != target_badge_alpha);
        int64 duration = is_morph ? NOTE_MORPH_DURATION_US : INDICATOR_ANIM_DURATION_US;
        double t = (double) (now - indicator_anim_start) / (double) duration;
        if (t >= 1.0) {
            cur_pill_h = target_pill_h;
            cur_dot1_alpha = target_dot1_alpha;
            cur_dot2_alpha = target_dot2_alpha;
            cur_note_alpha = target_note_alpha;
            cur_badge_alpha = target_badge_alpha;
            if (target_badge_alpha == 0.0) {
                active_badge_count = 0;
                indicator_area.width_request = 11;
            }
            indicator_tick_id = 0;
            indicator_area.queue_draw ();
            return Source.REMOVE;
        }

        double ease;
        if (is_morph) {
            // Smooth cubic ease-in-out so morph phases read clearly
            ease = (t < 0.5)
                ? 4.0 * t * t * t
                : 1.0 - Math.pow (-2.0 * t + 2.0, 3.0) / 2.0;
        } else {
            double inv = 1.0 - t;
            ease = 1.0 - inv * inv * inv;
        }

        cur_pill_h = start_pill_h + (target_pill_h - start_pill_h) * ease;
        cur_dot1_alpha = start_dot1_alpha + (target_dot1_alpha - start_dot1_alpha) * ease;
        cur_dot2_alpha = start_dot2_alpha + (target_dot2_alpha - start_dot2_alpha) * ease;
        cur_note_alpha = start_note_alpha + (target_note_alpha - start_note_alpha) * ease;
        cur_badge_alpha = start_badge_alpha + (target_badge_alpha - start_badge_alpha) * ease;

        indicator_area.queue_draw ();
        return Source.CONTINUE;
    }

    private static double smoothstep (double x) {
        double c = x.clamp (0.0, 1.0);
        return c * c * (3.0 - 2.0 * c);
    }

    private static void draw_morph_note (Cairo.Context cr, double cx, double cy, double cur_pill_h, Gdk.RGBA col, double p) {
        cr.save ();
        cr.set_source_rgba (col.red, col.green, col.blue, col.alpha);

        // Stage 1 (0.00 -> 0.52): dot stretches or focused pill slims directly into the stem bar
        double s_bar = smoothstep (p / 0.52);
        double bar_cx = cx + 0.45 * s_bar;
        double bar_w = 4.4 + (1.55 - 4.4) * s_bar;
        double bar_top_y = (cy - cur_pill_h / 2.0) * (1.0 - s_bar) + (cy - 4.6) * s_bar;
        double bar_bot_y = (cy + cur_pill_h / 2.0) * (1.0 - s_bar) + (cy + 2.65) * s_bar;
        double bar_h = double.max (bar_w, bar_bot_y - bar_top_y);

        draw_capsule (cr, bar_cx - bar_w / 2.0, bar_top_y, bar_w, bar_h, bar_w / 2.0);
        cr.fill ();

        // Stage 2 (0.22 -> 0.78): bottom of the bar swells and tilts out into the notehead
        double s_head = smoothstep ((p - 0.22) / 0.56);
        if (s_head > 0.005) {
            double start_head_cx = bar_cx;
            double start_head_cy = bar_bot_y - bar_w / 2.0;
            double start_r = bar_w / 2.0;

            double head_cx = start_head_cx + ((cx - 1.45) - start_head_cx) * s_head;
            double head_cy = start_head_cy + ((cy + 2.35) - start_head_cy) * s_head;
            double head_rx = start_r + (2.3 - start_r) * s_head;
            double head_ry = start_r + (1.7 - start_r) * s_head;
            double head_rot = -0.40 * s_head;

            cr.save ();
            cr.translate (head_cx, head_cy);
            cr.rotate (head_rot);
            cr.scale (head_rx, head_ry);
            cr.arc (0.0, 0.0, 1.0, 0.0, 2.0 * Math.PI);
            cr.fill ();
            cr.restore ();
        }

        // Stage 3 (0.48 -> 1.00): top tip of the stem bends/unfurls into the curved flag
        double p_flag = ((p - 0.48) / 0.52).clamp (0.0, 1.0);
        if (p_flag > 0.01) {
            double s_flag = 1.0 - (1.0 - p_flag) * (1.0 - p_flag);
            double stem_top_y = bar_top_y + bar_w / 2.0;

            double p0x = bar_cx, p0y = stem_top_y;
            double p1x = cx + 2.3, p1y = cy - 3.6;
            double p2x = cx + 3.8, p2y = cy - 1.8;
            double p3x = cx + 2.9, p3y = cy + 0.15;

            double q0x = p0x + (p1x - p0x) * s_flag;
            double q0y = p0y + (p1y - p0y) * s_flag;
            double q1x = p1x + (p2x - p1x) * s_flag;
            double q1y = p1y + (p2y - p1y) * s_flag;
            double q2x = p2x + (p3x - p2x) * s_flag;
            double q2y = p2y + (p3y - p2y) * s_flag;

            double r0x = q0x + (q1x - q0x) * s_flag;
            double r0y = q0y + (q1y - q0y) * s_flag;
            double r1x = q1x + (q2x - q1x) * s_flag;
            double r1y = q1y + (q2y - q1y) * s_flag;

            double bx = r0x + (r1x - r0x) * s_flag;
            double by = r0y + (r1y - r0y) * s_flag;

            cr.set_line_width (bar_w * 0.9);
            cr.set_line_cap (Cairo.LineCap.ROUND);
            cr.set_line_join (Cairo.LineJoin.ROUND);
            cr.move_to (p0x, p0y);
            cr.curve_to (q0x, q0y, r0x, r0y, bx, by);
            cr.stroke ();
        }

        cr.restore ();
    }

    private static string format_badge_text (int64 count) {
        if (count > 999) return "999+";
        return "%lld".printf (count);
    }

    private static Pango.Layout create_badge_layout (Gtk.Widget widget, string text, out double ink_x, out double ink_y, out double ink_w, out double ink_h) {
        var layout = widget.create_pango_layout (text);
        var opts = new Cairo.FontOptions ();
        opts.set_hint_metrics (Cairo.HintMetrics.OFF);
        opts.set_hint_style (Cairo.HintStyle.NONE);
        Pango.cairo_context_set_font_options (layout.get_context (), opts);
        layout.context_changed ();

        var font_desc = Pango.FontDescription.from_string ("Sans");
        font_desc.set_weight (Pango.Weight.ULTRABOLD);
        double font_px = (text.length <= 1) ? 7.0 : 5.9;
        font_desc.set_absolute_size (font_px * Pango.SCALE);
        layout.set_font_description (font_desc);

        Pango.Rectangle ink, logical;
        layout.get_extents (out ink, out logical);
        ink_x = (double) ink.x / (double) Pango.SCALE;
        ink_y = (double) ink.y / (double) Pango.SCALE;
        ink_w = (double) ink.width / (double) Pango.SCALE;
        ink_h = (double) ink.height / (double) Pango.SCALE;
        return layout;
    }

    private int compute_badge_slot_width (int64 count) {
        if (count < 100) {
            return 11;
        }
        string text = format_badge_text (count);
        double ix, iy, iw, ih;
        create_badge_layout (indicator_area, text, out ix, out iy, out iw, out ih);
        double badge_w = double.max (10.0, Math.ceil (iw) + 4.5);
        return (int) Math.ceil (badge_w) + 1;
    }

    private static void draw_morph_badge (Gtk.Widget widget, Cairo.Context cr, double cx, double cy, double cur_pill_h, Gdk.RGBA col, double p, int64 count, double alpha_mul) {
        string text = format_badge_text (count);
        double ix, iy, iw, ih;
        var layout = create_badge_layout (widget, text, out ix, out iy, out iw, out ih);

        double target_w = (text.length <= 2) ? 10.0 : double.max (10.0, Math.ceil (iw) + 4.5);
        double s = smoothstep (p);
        double w = 4.4 + (target_w - 4.4) * s;
        double h = double.max (4.4, cur_pill_h);
        double r = double.min (w, h) / 2.0;

        cr.save ();
        draw_capsule (cr, cx - w / 2.0, cy - h / 2.0, w, h, r);
        cr.set_source_rgba (col.red, col.green, col.blue, col.alpha * alpha_mul);
        cr.fill ();

        double text_alpha = ((p - 0.25) / 0.75).clamp (0.0, 1.0) * alpha_mul;
        if (text_alpha > 0.01 && count > 0) {
            double lum = 0.2126 * col.red + 0.7152 * col.green + 0.0722 * col.blue;
            if (lum > 0.80) {
                cr.set_source_rgba (0.08, 0.09, 0.11, 0.95 * text_alpha);
            } else {
                cr.set_source_rgba (1.0, 1.0, 1.0, 0.98 * text_alpha);
            }

            double tx = cx - (ix + iw / 2.0);
            double ty = cy - (iy + ih / 2.0);
            cr.move_to (tx, ty);
            Pango.cairo_update_layout (cr, layout);
            Pango.cairo_show_layout (cr, layout);
        }

        cr.restore ();
    }

    private static void draw_capsule (Cairo.Context cr, double x, double y, double w, double h, double r) {
        double rad = double.min (r, double.min (w, h) / 2.0);
        cr.new_sub_path ();
        cr.arc (x + w - rad, y + rad, rad, -Math.PI / 2.0, 0.0);
        cr.arc (x + w - rad, y + h - rad, rad, 0.0, Math.PI / 2.0);
        cr.arc (x + rad, y + h - rad, rad, Math.PI / 2.0, Math.PI);
        cr.arc (x + rad, y + rad, rad, Math.PI, 1.5 * Math.PI);
        cr.close_path ();
    }

    private bool draw_indicator (Gtk.Widget widget, Cairo.Context cr) {
        double alloc_w = (double) widget.get_allocated_width ();
        double alloc_h = (double) widget.get_allocated_height ();

        var toplevel = widget.get_toplevel ();
        bool is_light = (toplevel != null && toplevel.get_style_context ().has_class ("color-light"));

        Gdk.RGBA col = { 1.0, 1.0, 1.0, 1.0 };
        if (indicator_color_mode == "accent") {
            if (!widget.get_style_context ().lookup_color ("accent_color", out col)) {
                col = { 0.21, 0.54, 0.90, 1.0 };
            }
        } else if (indicator_color_mode == "icon" && has_icon_rgba) {
            col = is_light ? icon_light_rgba : icon_dark_rgba;
        } else if (is_light) {
            col = { 0.0, 0.0, 0.0, 0.85 };
        }

        const double W = 4.4;
        const double DOT_H = 4.4;
        const double GAP = 2.0;
        const double R = 2.2;

        double dot1_space = (cur_dot1_alpha > 0.005) ? cur_dot1_alpha * (DOT_H + GAP) : 0.0;
        double dot2_space = (cur_dot2_alpha > 0.005) ? cur_dot2_alpha * (DOT_H + GAP) : 0.0;
        double total_h = cur_pill_h + dot1_space + dot2_space;

        double x = (alloc_w - W) / 2.0;
        double y = (alloc_h - total_h) / 2.0;

        if (cur_dot1_alpha > 0.01) {
            draw_capsule (cr, x, y, W, DOT_H, R);
            cr.set_source_rgba (col.red, col.green, col.blue, col.alpha * cur_dot1_alpha);
            cr.fill ();
            y += dot1_space;
        }

        // Subtle glow/shadow behind main pill/dot (fades smoothly during pill <-> note/badge morph)
        double pill_alpha = (1.0 - cur_note_alpha) * (1.0 - cur_badge_alpha);
        double glow_alpha = (cur_pill_h - 4.4) / 6.1;
        if (glow_alpha > 0.02 && pill_alpha > 0.02 && !is_light) {
            draw_capsule (cr, x - 0.5, y - 0.5, W + 1.0, cur_pill_h + 1.0, R + 0.5);
            cr.set_source_rgba (col.red, col.green, col.blue, 0.28 * glow_alpha * pill_alpha);
            cr.fill ();
        }

        double center_x = alloc_w / 2.0;
        double center_y = y + cur_pill_h / 2.0;
        if (cur_badge_alpha > 0.005 && cur_note_alpha > 0.005) {
            Gdk.RGBA note_col = col;
            note_col.alpha *= (1.0 - cur_badge_alpha);
            draw_morph_note (cr, center_x, center_y, cur_pill_h, note_col, cur_note_alpha);
            draw_morph_badge (widget, cr, center_x, center_y, cur_pill_h, col, cur_badge_alpha, active_badge_count, cur_badge_alpha);
        } else if (cur_badge_alpha > 0.005) {
            draw_morph_badge (widget, cr, center_x, center_y, cur_pill_h, col, cur_badge_alpha, active_badge_count, 1.0);
        } else if (cur_note_alpha > 0.005) {
            draw_morph_note (cr, center_x, center_y, cur_pill_h, col, cur_note_alpha);
        } else {
            draw_capsule (cr, x, y, W, cur_pill_h, R);
            cr.set_source_rgba (col.red, col.green, col.blue, col.alpha);
            cr.fill ();
        }

        y += cur_pill_h + GAP;

        if (cur_dot2_alpha > 0.01) {
            draw_capsule (cr, x, y, W, DOT_H, R);
            cr.set_source_rgba (col.red, col.green, col.blue, col.alpha * cur_dot2_alpha);
            cr.fill ();
        }

        return true;
    }

    public override bool button_press_event (Gdk.EventButton event) {
        if (event.button == Gdk.BUTTON_SECONDARY) {
            return true;
        } else if (event.button == Gdk.BUTTON_MIDDLE) {
            launch_new_instance (event.time);
            return true;
        } else if (event.button == Gdk.BUTTON_PRIMARY) {
            press_start_x = event.x_root;
            press_start_y = event.y_root;
            potential_drag = true;
            is_dragging = false;
        }
        return base.button_press_event (event);
    }

    public void cancel_drag () {
        potential_drag = false;
        if (is_dragging) {
            is_dragging = false;
            get_style_context ().remove_class ("drag-source");
        }
    }

    public override bool grab_broken_event (Gdk.EventGrabBroken event) {
        if (is_dragging) {
            potential_drag = false;
            is_dragging = false;
            get_style_context ().remove_class ("drag-source");
            pointer_drag_ended (this, press_start_x, press_start_y);
        }
        return base.grab_broken_event (event);
    }

    public override void unmap () {
        if (is_dragging) {
            potential_drag = false;
            is_dragging = false;
            get_style_context ().remove_class ("drag-source");
            pointer_drag_ended (this, press_start_x, press_start_y);
        }
        base.unmap ();
    }

    public override bool motion_notify_event (Gdk.EventMotion event) {
        if (potential_drag) {
            if ((event.state & Gdk.ModifierType.BUTTON1_MASK) == 0) {
                potential_drag = false;
                if (is_dragging) {
                    is_dragging = false;
                    get_style_context ().remove_class ("drag-source");
                    pointer_drag_ended (this, event.x_root, event.y_root);
                }
                return base.motion_notify_event (event);
            }
            double dx = event.x_root - press_start_x;
            double dy = event.y_root - press_start_y;
            // Generous drag threshold (16px) to avoid eating normal clicks as drags
            if (!is_dragging && (dx.abs () > 16 || dy.abs () > 16)) {
                if (workspace_index >= 0 || is_pinned) {
                    is_dragging = true;
                    get_style_context ().add_class ("drag-source");
                    pointer_drag_started (this, event.x_root, event.y_root);
                }
            }
            if (is_dragging) {
                pointer_drag_motion (this, event.x_root, event.y_root);
                return true;
            }
        }
        return base.motion_notify_event (event);
    }

    public override bool button_release_event (Gdk.EventButton event) {
        if (event.button == Gdk.BUTTON_SECONDARY) {
            show_context_menu (event);
            return true;
        } else if (event.button == Gdk.BUTTON_PRIMARY) {
            potential_drag = false;
            if (is_dragging) {
                is_dragging = false;
                get_style_context ().remove_class ("drag-source");
                pointer_drag_ended (this, event.x_root, event.y_root);
                return true;
            } else {
                handle_click (event.time);
                return true;
            }
        }
        return base.button_release_event (event);
    }

    public void handle_click (uint32 event_time = 0) {
        int64 now = GLib.get_monotonic_time ();
        // Debounce: ignore rapid clicks within 350ms to prevent accidental double-clicks
        if (now - last_click_monotonic < 350 * 1000) {
            return;
        }
        last_click_monotonic = now;

        // Protection: ignore clicks while app is currently launching
        if (is_launching) {
            return;
        }

        item_activated ();
        var gala = GalaIntegration.get_default ();

        if (is_tray_item) {
            var wins_tray = gala.get_windows_for_app (app_id);
            if (wins_tray.size == 0) {
                var sni = TrayDbusServices.get_default ().find_sni_for_app (app_id);
                if (sni != null) {
                    sni.activate (0, 0);
                } else {
                    launch_new_instance (event_time);
                }
                return;
            }

            if (wins_tray.size == 1) {
                var target_win = wins_tray[0];
                int cur_ws = gala.active_workspace_index;
                bool is_on_cur_ws = (target_win.on_all_workspaces || target_win.workspace_index == cur_ws);
                bool will_minimize = (is_on_cur_ws && target_win.has_focus && !target_win.is_hidden);

                if (will_minimize) {
                    set_optimistic_focused (false);
                    gala.minimize_window (target_win.uid);
                } else {
                    set_optimistic_focused (true);
                    if (!is_on_cur_ws) {
                        gala.move_window_to_workspace (target_win.uid, cur_ws);
                    }
                    gala.focus_window (target_win.uid);
                }
                return;
            }

            // Multiple windows: overview per user request ("Давай выводить overview по окнам приложения")
            string target_id = app_id;
            if (wins_tray.size > 0 && wins_tray[0].app_id.length > 0) {
                target_id = wins_tray[0].app_id;
            }
            if (!target_id.has_suffix (".desktop")) {
                target_id = target_id + ".desktop";
            }
            gala.show_windows_for (target_id);
            return;
        }

        if (is_auxiliary && auxiliary_uid != 0) {
            set_optimistic_focused (true);
            gala.focus_window (auxiliary_uid);
            return;
        }

        Gee.ArrayList<TaskbarWindow> wins;
        if (workspace_index >= 0) {
            wins = gala.get_windows_for_app_on_workspace (app_id, workspace_index);
            if (wins.size == 0) {
                wins = gala.get_windows_for_app (app_id);
            }
        } else {
            wins = gala.get_windows_for_app (app_id);
        }

        if (wins.size == 0) {
            launch_new_instance (event_time);
            return;
        }

        bool switching_workspace = (workspace_index >= 0 && gala.active_workspace_index != workspace_index);

        // If single window, or switching from another workspace: directly focus the window!
        // No Gala spread overview should ever pop up when switching workspaces.
        if (wins.size == 1 || switching_workspace) {
            TaskbarWindow target_win = wins[0];
            int target_ws = (workspace_index >= 0) ? workspace_index : gala.active_workspace_index;
            bool found_ws_win = false;
            foreach (var w in wins) {
                if (w.workspace_index == target_ws && !w.is_hidden) {
                    target_win = w;
                    found_ws_win = true;
                    break;
                }
            }
            if (!found_ws_win) {
                foreach (var w in wins) {
                    if (w.workspace_index == target_ws) {
                        target_win = w;
                        break;
                    }
                }
            }

            bool will_minimize = (!switching_workspace &&
                                 target_win.has_focus &&
                                 !target_win.is_hidden &&
                                 (target_win.on_all_workspaces || target_win.workspace_index == gala.active_workspace_index));

            if (will_minimize) {
                set_optimistic_focused (false);
            } else {
                set_optimistic_focused (true);
            }
            item_activated ();
            gala.focus_window (target_win.uid);
            return;
        }

        // Multiple windows on the CURRENT workspace
        bool has_focused_window = false;
        for (int i = 0; i < wins.size; i++) {
            if (wins[i].has_focus && !wins[i].is_hidden && wins[i].workspace_index == gala.active_workspace_index) {
                has_focused_window = true;
                break;
            }
        }

        string target_id = app_id;
        if (wins.size > 0 && wins[0].app_id.length > 0) {
            target_id = wins[0].app_id;
        }
        if (!target_id.has_suffix (".desktop")) {
            target_id = target_id + ".desktop";
        }

        // Only if already focused on current workspace, spread windows to let user choose
        if (has_focused_window) {
            gala.show_windows_for (target_id);
        } else {
            // Otherwise directly focus/unminimize primary window (no spread overview)
            set_optimistic_focused (true);
            item_activated ();
            TaskbarWindow target_win = wins[0];
            foreach (var w in wins) {
                if (w.workspace_index == gala.active_workspace_index && !w.is_hidden) {
                    target_win = w;
                    break;
                }
            }
            gala.focus_window (target_win.uid);
        }
    }

    private void launch_new_instance (uint32 event_time = 0) {
        if (app_info != null) {
            set_launching (true);
            try {
                var display = get_display ();
                var launch_ctx = display.get_app_launch_context ();
                uint32 ts = (event_time != 0) ? event_time : Gtk.get_current_event_time ();
                launch_ctx.set_timestamp (ts);
                app_info.launch (null, launch_ctx);
            } catch (Error e) {
                try {
                    app_info.launch (null, null);
                } catch (Error e2) {
                    warning ("Failed to launch %s: %s", app_id, e2.message);
                    set_launching (false);
                    return;
                }
            }

            set_optimistic_focused (true);

            // Active responsive sync during startup: check every 100ms for up to 10 seconds
            int poll_ticks = 0;
            GLib.Timeout.add (100, () => {
                poll_ticks++;
                var gala = GalaIntegration.get_default ();
                gala.queue_sync ();
                var wins = gala.get_windows_for_app (app_id);
                if (wins.size > 0) {
                    set_launching (false);
                    return false;
                }
                if (poll_ticks >= 100 || !is_launching) {
                    return false;
                }
                return true;
            });
        }
    }

    private void popup_menu_safely (Gtk.Menu menu, Gdk.Gravity widget_anchor, Gdk.Gravity menu_anchor) {
        if (active_context_menu != null && active_context_menu != menu) {
            active_context_menu.popdown ();
            if (active_context_menu.get_attach_widget () != null) {
                active_context_menu.detach ();
            }
            active_context_menu = null;
        }
        active_context_menu = menu;
        menu.attach_to_widget (this, null);
        menu.deactivate.connect (() => {
            GLib.Idle.add (() => {
                if (active_context_menu == menu) {
                    if (menu.get_attach_widget () != null) {
                        menu.detach ();
                    }
                    active_context_menu = null;
                }
                return GLib.Source.REMOVE;
            });
        });
        menu.show_all ();
        // Defer popup until after button_press_event finishes so gtk_grab_notify never hits a mid-dispatch event controller
        GLib.Idle.add (() => {
            if (active_context_menu == menu && this.get_realized () && this.get_mapped ()) {
                menu.popup_at_widget (this, widget_anchor, menu_anchor, null);
            }
            return GLib.Source.REMOVE;
        });
    }

    private void show_context_menu (Gdk.EventButton? event) {
        var menu = new Gtk.Menu ();
        menu.get_style_context ().add_class ("taskbar-menu");

        var gala = GalaIntegration.get_default ();

        // If tray item has an active SNI DBusMenu, prepend its native quick actions
        if (is_tray_item) {
            var sni = TrayDbusServices.get_default ().find_sni_for_app (app_id);
            if (sni != null && sni.menu_path.length > 0) {
                var sni_menu_items = sni.get_menu_items_sync ();
                bool added_any = false;
                foreach (var mi in sni_menu_items) {
                    if (mi.is_separator) {
                        menu.add (new Gtk.SeparatorMenuItem ());
                    } else {
                        var item = new Gtk.MenuItem.with_label (mi.label);
                        item.sensitive = mi.enabled;
                        int32 cid = mi.id;
                        item.activate.connect (() => {
                            menu.popdown ();
                            sni.activate_menu_item (cid);
                        });
                        menu.add (item);
                        added_any = true;
                    }
                }
                if (added_any) {
                    menu.add (new Gtk.SeparatorMenuItem ());
                }
            }
        }

        if (is_auxiliary && auxiliary_uid != 0) {
            string title = auxiliary_title.length > 0 ? auxiliary_title : _("Картинка в картинке");
            var title_item = new Gtk.MenuItem.with_label (title);
            title_item.sensitive = false;
            menu.add (title_item);
            menu.add (new Gtk.SeparatorMenuItem ());

            var close_item = new Gtk.MenuItem.with_label (_("Закрыть"));
            close_item.activate.connect (() => {
                menu.popdown ();
                gala.close_window (auxiliary_uid);
            });
            menu.add (close_item);

            popup_menu_safely (menu, Gdk.Gravity.SOUTH, Gdk.Gravity.NORTH);
            return;
        }

        var wins = gala.get_windows_for_app (app_id);

        // 1. Open windows (if multiple)
        if (wins.size > 1) {
            foreach (var win in wins) {
                string title = win.title.length > 0 ? win.title : app_name;
                if (title.length > 40) {
                    title = title.substring (0, 37) + "...";
                }
                var win_item = new Gtk.MenuItem.with_label (title);
                uint64 target_uid = win.uid;
                win_item.activate.connect (() => {
                    menu.popdown ();
                    gala.focus_window (target_uid);
                });
                menu.add (win_item);
            }
            menu.add (new Gtk.SeparatorMenuItem ());
        }

        // 2. Desktop Actions from .desktop file (skip for tray items which already provide native DBusMenu)
        if (!is_tray_item && app_info != null) {
            var actions = app_info.list_actions ();
            if (actions.length > 0) {
                foreach (var action in actions) {
                    string action_label = app_info.get_action_name (action);
                    var action_item = new Gtk.MenuItem.with_label (action_label);
                    string act_name = action;
                    action_item.activate.connect (() => {
                        menu.popdown ();
                        try {
                            var ctx = get_display ().get_app_launch_context ();
                            app_info.launch_action (act_name, ctx);
                        } catch (Error e) {
                            warning ("Failed to launch action %s: %s", act_name, e.message);
                        }
                    });
                    menu.add (action_item);
                }
                menu.add (new Gtk.SeparatorMenuItem ());
            }
        }

        // 3. Keep in Dock / Закрепить или открепить
        if (is_tray_item) {
            bool pinned = is_app_tray_pinned (app_id);
            if (pinned) {
                var unpin_item = new Gtk.MenuItem.with_label (_("Открепить от трея"));
                unpin_item.activate.connect (() => {
                    menu.popdown ();
                    GLib.Idle.add (() => {
                        set_app_tray_pinned (app_id, false);
                        return GLib.Source.REMOVE;
                    });
                });
                menu.add (unpin_item);
            } else {
                var pin_item = new Gtk.MenuItem.with_label (_("Закрепить в трее"));
                pin_item.activate.connect (() => {
                    menu.popdown ();
                    GLib.Idle.add (() => {
                        set_app_tray_pinned (app_id, true);
                        set_app_tray_app (app_id, true);
                        return GLib.Source.REMOVE;
                    });
                });
                menu.add (pin_item);
            }

            var unmove_item = new Gtk.MenuItem.with_label (_("Переместить на панель"));
            unmove_item.activate.connect (() => {
                menu.popdown ();
                GLib.Idle.add (() => {
                    set_app_tray_pinned (app_id, false);
                    set_app_tray_app (app_id, false);
                    return GLib.Source.REMOVE;
                });
            });
            menu.add (unmove_item);
        } else {
            bool pinned = is_pinned || is_app_pinned (app_id);
            if (pinned) {
                var unpin_item = new Gtk.MenuItem.with_label (_("Открепить от панели"));
                unpin_item.activate.connect (() => {
                    menu.popdown ();
                    GLib.Idle.add (() => {
                        set_app_pinned (app_id, false);
                        return GLib.Source.REMOVE;
                    });
                });
                menu.add (unpin_item);
            } else {
                var pin_item = new Gtk.MenuItem.with_label (_("Закрепить в панели"));
                pin_item.activate.connect (() => {
                    menu.popdown ();
                    GLib.Idle.add (() => {
                        set_app_pinned (app_id, true);
                        return GLib.Source.REMOVE;
                    });
                });
                menu.add (pin_item);
            }

            var move_to_tray_item = new Gtk.MenuItem.with_label (_("Переместить в трей"));
            move_to_tray_item.activate.connect (() => {
                menu.popdown ();
                GLib.Idle.add (() => {
                    set_app_tray_app (app_id, true);
                    return GLib.Source.REMOVE;
                });
            });
            menu.add (move_to_tray_item);
        }

        // 4. Close (if running)
        if (wins.size > 0) {
            menu.add (new Gtk.SeparatorMenuItem ());
            string close_label = wins.size > 1 ? "Закрыть все окна" : "Закрыть";
            var close_item = new Gtk.MenuItem.with_label (close_label);
            close_item.activate.connect (() => {
                menu.popdown ();
                foreach (var win in wins) {
                    gala.close_window (win.uid);
                }
            });
            menu.add (close_item);
        }

        popup_menu_safely (menu, Gdk.Gravity.SOUTH_WEST, Gdk.Gravity.NORTH_WEST);
    }

    public static bool is_app_pinned (string app_id) {
        try {
            var settings = new GLib.Settings ("io.elementary.dock");
            string[] launchers = settings.get_strv ("launchers");
            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var l in launchers) {
                if (l == app_id || l == target_canonical) {
                    return true;
                }
                var l_info = find_app_info (l);
                if (l_info != null && target_info != null && l_info.get_id () == target_info.get_id ()) {
                    return true;
                }
                string l_clean = l.has_suffix (".desktop") ? l.substring (0, l.length - 8) : l;
                if (l_clean.ascii_casecmp (target_clean) == 0) {
                    return true;
                }
            }
        } catch (Error e) {
            warning ("Error reading dock launchers: %s", e.message);
        }
        return false;
    }


    public void set_indicator_color_mode (string mode) {
        if (indicator_color_mode == mode) return;
        indicator_color_mode = mode;
        apply_indicator_color ();
        last_rendered_running = false;
        last_rendered_focused = false;
        last_rendered_count = -1;
        update_indicators ();
    }

    private void apply_indicator_color () {
        has_icon_rgba = false;
        if (indicator_color_mode == "icon") {
            string? dom = extract_dominant_color ();
            if (dom != null) {
                string dark_col, light_col;
                calculate_adaptive_colors (dom, out dark_col, out light_col);
                if (icon_dark_rgba.parse (dark_col) && icon_light_rgba.parse (light_col)) {
                    has_icon_rgba = true;
                }
            }
        }
        if (indicator_area != null) {
            indicator_area.queue_draw ();
        }
        update_focus_tint ();
    }

    private void update_focus_tint () {
        if (focus_tint_provider == null) {
            return;
        }
        bool is_light = false;
        bool is_dark_panel = false;
        bool is_dark_opaque = false;
        Gtk.Widget? anc = this;
        while (anc != null) {
            var actx = anc.get_style_context ();
            if (actx.has_class ("color-light")) {
                is_light = true;
                break;
            }
            if (actx.has_class ("color-dark")) {
                is_dark_panel = true;
                is_dark_opaque = actx.has_class ("translucent") || actx.has_class ("maximized");
                break;
            }
            anc = anc.get_parent ();
        }
        string css = "";
        if (is_running && is_focused && !is_light && is_dark_panel && is_dark_opaque && (indicator_color_mode == "icon" || indicator_color_mode == "accent")) {
            Gdk.RGBA col = { 1.0, 1.0, 1.0, 1.0 };
            bool valid = false;
            if (indicator_color_mode == "accent") {
                if (!get_style_context ().lookup_color ("accent_color", out col)) {
                    col = { 0.21, 0.54, 0.90, 1.0 };
                }
                valid = true;
            } else if (indicator_color_mode == "icon" && has_icon_rgba) {
                col = icon_dark_rgba;
                valid = true;
            }
            if (valid) {
                int r = (int) Math.round (col.red * 255.0).clamp (0, 255);
                int g = (int) Math.round (col.green * 255.0).clamp (0, 255);
                int b = (int) Math.round (col.blue * 255.0).clamp (0, 255);
                css = ".translucent.color-dark .taskbar-item.focused, .translucent.color-dark button.taskbar-item.focused, .maximized.color-dark .taskbar-item.focused, .maximized.color-dark button.taskbar-item.focused { background-color: rgba(42, 42, 46, 0.92); background-image: linear-gradient(to bottom, rgba(%d, %d, %d, 0.08), rgba(%d, %d, %d, 0.08)); border: 1px solid rgba(%d, %d, %d, 0.24); }".printf (r, g, b, r, g, b, r, g, b);
            }
        }
        if (css == last_focus_tint_css) {
            return;
        }
        last_focus_tint_css = css;
        try {
            focus_tint_provider.load_from_data (css);
        } catch (Error e) {
            warning ("Focus tint CSS error: %s", e.message);
        }
    }

    private void calculate_adaptive_colors (string color_str, out string dark_bg_color, out string light_bg_color) {
        var c = Gdk.RGBA ();
        if (!c.parse (color_str)) {
            dark_bg_color = "#ffffff";
            light_bg_color = "rgba(0, 0, 0, 0.85)";
            return;
        }

        double l = 0.299 * c.red + 0.587 * c.green + 0.114 * c.blue;

        // 1. Dark wallpaper variant:
        // Text is white. If dominant color is too dark (e.g. Notion), lift towards white to ensure high contrast.
        double r_dark = c.red;
        double g_dark = c.green;
        double b_dark = c.blue;
        if (l < 0.55) {
            double lift = (0.55 - l) / 0.55;
            r_dark = r_dark + (1.0 - r_dark) * (lift * 0.75);
            g_dark = g_dark + (1.0 - g_dark) * (lift * 0.75);
            b_dark = b_dark + (1.0 - b_dark) * (lift * 0.75);
        }
        int rd = (int) (r_dark * 255.0 + 0.5).clamp (0, 255);
        int gd = (int) (g_dark * 255.0 + 0.5).clamp (0, 255);
        int bd = (int) (b_dark * 255.0 + 0.5).clamp (0, 255);
        dark_bg_color = "#%02x%02x%02x".printf (rd, gd, bd);

        // 2. Light wallpaper variant (.color-light):
        // Text is dark. If dominant color is too bright (e.g. Files yellow, pastel), deepen towards dark text.
        double r_light = c.red;
        double g_light = c.green;
        double b_light = c.blue;
        if (l > 0.45) {
            double darken = (l - 0.45) / 0.55;
            double factor = 1.0 - (darken * 0.55);
            r_light = r_light * factor;
            g_light = g_light * factor;
            b_light = b_light * factor;
        }
        int rl = (int) (r_light * 255.0 + 0.5).clamp (0, 255);
        int gl = (int) (g_light * 255.0 + 0.5).clamp (0, 255);
        int bl = (int) (b_light * 255.0 + 0.5).clamp (0, 255);
        light_bg_color = "#%02x%02x%02x".printf (rl, gl, bl);
    }

    private string? extract_dominant_color () {
        if (cached_dominant_color != null) {
            return cached_dominant_color;
        }

        string user_theme = "Reversal-dark";
        if (interface_settings != null) {
            user_theme = interface_settings.get_string ("icon-theme");
        }

        var custom_theme = new Gtk.IconTheme ();
        string[] paths;
        Gtk.IconTheme.get_default ().get_search_path (out paths);
        custom_theme.set_search_path (paths);
        if (user_theme != null && user_theme.length > 0) {
            custom_theme.set_custom_theme (user_theme);
        }

        Gdk.Pixbuf? pb = null;
        if (app_info != null) {
            var gicon = app_info.get_icon ();
            if (gicon != null) {
                var info = custom_theme.lookup_by_gicon (gicon, 16, Gtk.IconLookupFlags.FORCE_SIZE);
                if (info != null) {
                    try {
                        pb = info.load_icon ();
                    } catch (Error e) {}
                }
            }
        }

        string icon_name = app_id.replace (".desktop", "");
        if (pb == null) {
            if (custom_theme.has_icon (icon_name)) {
                try {
                    pb = custom_theme.load_icon (icon_name, 16, Gtk.IconLookupFlags.FORCE_SIZE);
                } catch (Error e) {}
            }
        }

        if (pb == null) {
            var default_theme = Gtk.IconTheme.get_default ();
            if (default_theme.has_icon (icon_name)) {
                try {
                    pb = default_theme.load_icon (icon_name, 16, Gtk.IconLookupFlags.FORCE_SIZE);
                } catch (Error e) {}
            }
        }

        if (pb == null && icon_image.get_storage_type () == Gtk.ImageType.PIXBUF) {
            pb = icon_image.get_pixbuf ();
        }

        if (pb == null) {
            return null;
        }

        Gdk.Pixbuf scaled = pb;
        if (pb.width != 16 || pb.height != 16) {
            scaled = pb.scale_simple (16, 16, Gdk.InterpType.BILINEAR);
            if (scaled == null) scaled = pb;
        }

        unowned uint8[] pixels = scaled.get_pixels_with_length ();
        int rowstride = scaled.get_rowstride ();
        int n_channels = scaled.get_n_channels ();
        int width = scaled.get_width ();
        int height = scaled.get_height ();

        double r = 0, g = 0, b = 0, weight_sum = 0;
        double fallback_r = 0, fallback_g = 0, fallback_b = 0;
        int count = 0;

        for (int y = 0; y < height; y++) {
            for (int x = 0; x < width; x++) {
                int offset = y * rowstride + x * n_channels;
                if (offset + n_channels > pixels.length) continue;

                int alpha = (n_channels == 4) ? pixels[offset + 3] : 255;
                if (alpha > 50) {
                    int pr = pixels[offset];
                    int pg = pixels[offset + 1];
                    int pb_col = pixels[offset + 2];

                    fallback_r += pr;
                    fallback_g += pg;
                    fallback_b += pb_col;
                    count++;

                    int p_max = int.max (pr, int.max (pg, pb_col));
                    int p_min = int.min (pr, int.min (pg, pb_col));

                    int delta = p_max - p_min;
                    double weight = (double) (delta * delta) + 10.0;

                    if (p_max > 240 && p_min > 240) weight = 1.0;
                    if (p_max < 30) weight = 1.0;

                    r += pr * weight;
                    g += pg * weight;
                    b += pb_col * weight;
                    weight_sum += weight;
                }
            }
        }

        if (count == 0) return null;

        int final_r = (int) ((fallback_r / count) + 0.5);
        int final_g = (int) ((fallback_g / count) + 0.5);
        int final_b = (int) ((fallback_b / count) + 0.5);

        if (weight_sum > count * 15) {
            final_r = (int) ((r / weight_sum) + 0.5);
            final_g = (int) ((g / weight_sum) + 0.5);
            final_b = (int) ((b / weight_sum) + 0.5);
        }

        cached_dominant_color = "#%02x%02x%02x".printf (final_r, final_g, final_b);
        return cached_dominant_color;
    }

    public static void set_app_pinned (string app_id, bool pinned) {
        try {
            var settings = new GLib.Settings ("io.elementary.dock");
            string[] launchers = settings.get_strv ("launchers");
            string[] list = {};

            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var l in launchers) {
                if (l == null || l.length == 0) continue;
                if (l == app_id || l == target_canonical) {
                    continue;
                }
                var l_info = find_app_info (l);
                if (l_info != null && target_info != null && l_info.get_id () == target_info.get_id ()) {
                    continue;
                }
                string l_clean = l.has_suffix (".desktop") ? l.substring (0, l.length - 8) : l;
                if (l_clean.ascii_casecmp (target_clean) == 0) {
                    continue;
                }
                list += l;
            }

            if (pinned && target_canonical != null && target_canonical.length > 0) {
                list += target_canonical;
            }

            settings.set_strv ("launchers", list);
        } catch (Error e) {
            warning ("Error updating dock launchers: %s", e.message);
        }
    }

    public static bool is_app_tray_pinned (string app_id) {
        try {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src == null || src.lookup ("io.elementary.desktop.wingpanel", true) == null) return false;
            var schema = src.lookup ("io.elementary.desktop.wingpanel", true);
            if (!schema.has_key ("tray-pinned")) return false;

            var settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
            string[] pinned = settings.get_strv ("tray-pinned");
            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var p in pinned) {
                if (p == app_id || p == target_canonical) return true;
                var p_info = find_app_info (p);
                if (p_info != null && target_info != null && p_info.get_id () == target_info.get_id ()) return true;
                string p_clean = p.has_suffix (".desktop") ? p.substring (0, p.length - 8) : p;
                if (p_clean.ascii_casecmp (target_clean) == 0) return true;
            }
        } catch (Error e) {}
        return false;
    }

    public static void set_app_tray_pinned (string app_id, bool pinned) {
        try {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src == null || src.lookup ("io.elementary.desktop.wingpanel", true) == null) return;
            var schema = src.lookup ("io.elementary.desktop.wingpanel", true);
            if (!schema.has_key ("tray-pinned")) return;

            var settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
            string[] old_pinned = settings.get_strv ("tray-pinned");
            string[] list = {};

            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var p in old_pinned) {
                if (p == null || p.length == 0) continue;
                if (p == app_id || p == target_canonical) continue;
                var p_info = find_app_info (p);
                if (p_info != null && target_info != null && p_info.get_id () == target_info.get_id ()) continue;
                string p_clean = p.has_suffix (".desktop") ? p.substring (0, p.length - 8) : p;
                if (p_clean.ascii_casecmp (target_clean) == 0) continue;
                list += p;
            }

            if (pinned && target_canonical != null && target_canonical.length > 0) {
                list += target_canonical;
            }

            settings.set_strv ("tray-pinned", list);
        } catch (Error e) {
            warning ("Error updating tray pinned: %s", e.message);
        }
    }

    public static bool is_app_tray_app (string app_id) {
        try {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src == null || src.lookup ("io.elementary.desktop.wingpanel", true) == null) return false;
            var schema = src.lookup ("io.elementary.desktop.wingpanel", true);
            if (!schema.has_key ("tray-apps")) return false;

            var settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
            string[] apps = settings.get_strv ("tray-apps");
            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var a in apps) {
                if (a == app_id || a == target_canonical) return true;
                var a_info = find_app_info (a);
                if (a_info != null && target_info != null && a_info.get_id () == target_info.get_id ()) return true;
                string a_clean = a.has_suffix (".desktop") ? a.substring (0, a.length - 8) : a;
                if (a_clean.ascii_casecmp (target_clean) == 0) return true;
            }
        } catch (Error e) {}
        return false;
    }

    public static void set_app_tray_app (string app_id, bool in_tray) {
        try {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src == null || src.lookup ("io.elementary.desktop.wingpanel", true) == null) return;
            var schema = src.lookup ("io.elementary.desktop.wingpanel", true);
            if (!schema.has_key ("tray-apps")) return;

            var settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
            string[] old_apps = settings.get_strv ("tray-apps");
            string[] list = {};

            var target_info = find_app_info (app_id);
            string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
            string target_clean = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

            foreach (var a in old_apps) {
                if (a == null || a.length == 0) continue;
                if (a == app_id || a == target_canonical) continue;
                var a_info = find_app_info (a);
                if (a_info != null && target_info != null && a_info.get_id () == target_info.get_id ()) continue;
                string a_clean = a.has_suffix (".desktop") ? a.substring (0, a.length - 8) : a;
                if (a_clean.ascii_casecmp (target_clean) == 0) continue;
                list += a;
            }

            if (in_tray && target_canonical != null && target_canonical.length > 0) {
                list += target_canonical;
            }

            settings.set_strv ("tray-apps", list);
        } catch (Error e) {
            warning ("Error updating tray apps: %s", e.message);
        }
    }
}

}
