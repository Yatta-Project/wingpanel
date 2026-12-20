/*
 * Custom Pantheon Avatar Indicator
 * Provides a protruding 60px corner profile avatar with dodge/shrink behavior
 * and a comprehensive session & settings popover.
 *
 * In compact mode, docks into an authentic Marble 28x28 squircle island (border-radius: 9px)
 * where the avatar fills 100% of the container, framed by the container's 1px border stroke.
 */

[DBus (name = "org.freedesktop.Accounts")]
public interface Wingpanel.Widgets.AccountsManager : GLib.Object {
    public abstract ObjectPath find_user_by_name (string name) throws GLib.DBusError, GLib.IOError;
    public abstract ObjectPath find_user_by_id (int64 id) throws GLib.DBusError, GLib.IOError;
}

[DBus (name = "org.freedesktop.Accounts.User")]
public interface Wingpanel.Widgets.AccountsUser : GLib.Object {
    public abstract string icon_file { owned get; }
    public abstract string real_name { owned get; }
    public abstract string user_name { owned get; }
    public signal void changed ();
}

public class Wingpanel.Widgets.AvatarWidget : Gtk.EventBox {
    private const double EXPANDED_W = 65.0;
    private const double EXPANDED_H = 65.0;
    private const double EXPANDED_R = 32.5;
    private const double EXPANDED_OFFSET_X = 28.0;
    private const double EXPANDED_OFFSET_Y = 24.0;

    private const double COMPACT_W = 30.0;
    private const double COMPACT_H = 30.0;
    private const double COMPACT_R = 9.0;
    private const double COMPACT_OFFSET_X = 18.0;
    private const double COMPACT_OFFSET_Y = 18.0;

    private const int EXPANDED_WIDTH = 76;
    private const int EXPANDED_HEIGHT = 74;

    private Gtk.DrawingArea draw_area;
    private Gdk.Pixbuf? cached_avatar_pixbuf = null;
    private string avatar_path = "";

    private AccountsUser? accounts_user = null;
    private GLib.FileMonitor? file_monitor = null;
    private GLib.FileMonitor? target_monitor = null;

    private bool _is_compact = false;
    private bool is_hovered = false;
    private double current_progress = 0.0;
    private double target_progress = 0.0;
    private double start_progress = 0.0;
    private int64 anim_start_time = 0;
    private int64 current_anim_duration_us = 340000;
    private uint tick_id = 0;
    private int last_emitted_margin_end = -1;
    private int last_emitted_content_offset = -1;

    public signal void pointing_rect_changed ();
    public signal void margin_end_changed (int margin_end);
    public signal void content_offset_changed (int offset);

    public bool is_compact {
        get { return _is_compact; }
        set {
            if (_is_compact != value) {
                _is_compact = value;
                animate_to (_is_compact ? 1.0 : 0.0);
                pointing_rect_changed ();
            }
        }
    }

    public void redraw_avatar () {
        if (draw_area != null) {
            draw_area.queue_draw ();
        }
    }

    public AvatarWidget () {
        can_focus = true;
        visible = true;
        halign = Gtk.Align.END;
        valign = Gtk.Align.START;

        int init_w = _is_compact ? 37 : EXPANDED_WIDTH;
        int init_h = _is_compact ? 36 : EXPANDED_HEIGHT;
        set_size_request (init_w, init_h);

        get_style_context ().add_class ("avatar-button");

        // Hover tracking
        add_events (Gdk.EventMask.ENTER_NOTIFY_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK);
        enter_notify_event.connect (() => {
            is_hovered = true;
            redraw_avatar ();
            return false;
        });
        leave_notify_event.connect (() => {
            is_hovered = false;
            redraw_avatar ();
            return false;
        });

        var motion = new Gtk.EventControllerMotion (this);
        motion.enter.connect (() => {
            is_hovered = true;
            redraw_avatar ();
        });
        motion.leave.connect (() => {
            is_hovered = false;
            redraw_avatar ();
        });

        // Theme / wallpaper style updates
        style_updated.connect (() => {
            redraw_avatar ();
        });

        draw_area = new Gtk.DrawingArea ();
        draw_area.visible = true;
        draw_area.set_size_request (init_w, init_h);
        draw_area.draw.connect (on_draw);
        add (draw_area);

        init_accounts_service ();
        resolve_avatar_path ();
        load_avatar ();
        update_tooltip ();
    }

    private void init_accounts_service () {
        try {
            AccountsManager mgr = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.freedesktop.Accounts",
                "/org/freedesktop/Accounts"
            );
            string user_name = GLib.Environment.get_user_name ();
            var user_path = mgr.find_user_by_name (user_name);
            accounts_user = Bus.get_proxy_sync (
                BusType.SYSTEM,
                "org.freedesktop.Accounts",
                user_path
            );
            if (accounts_user != null) {
                accounts_user.changed.connect (() => {
                    GLib.Idle.add (() => {
                        reload_avatar ();
                        return Source.REMOVE;
                    });
                });
            }
        } catch (Error e) {
            warning ("AvatarIndicator: Could not connect to AccountsService: %s", e.message);
        }
    }

    private void reload_avatar () {
        resolve_avatar_path ();
        load_avatar ();
        update_tooltip ();
        draw_area.queue_draw ();
    }

    private void resolve_avatar_path () {
        string new_path = "";

        // 1. First priority: AccountsService user.icon_file
        if (accounts_user != null) {
            try {
                string act_icon = accounts_user.icon_file;
                if (act_icon != null && act_icon.length > 0 && FileUtils.test (act_icon, FileTest.EXISTS)) {
                    new_path = act_icon;
                }
            } catch (Error e) {
                // Ignore
            }
        }

        // 2. Second priority: ~/.face
        if (new_path.length == 0) {
            string home_face = Path.build_filename (GLib.Environment.get_home_dir (), ".face");
            if (FileUtils.test (home_face, FileTest.EXISTS)) {
                new_path = home_face;
            }
        }

        // 3. Third priority: ~/.face.icon
        if (new_path.length == 0) {
            string home_face_icon = Path.build_filename (GLib.Environment.get_home_dir (), ".face.icon");
            if (FileUtils.test (home_face_icon, FileTest.EXISTS)) {
                new_path = home_face_icon;
            }
        }

        // 4. Fourth priority: /var/lib/AccountsService/icons/<username>
        if (new_path.length == 0) {
            string acct_path = "/var/lib/AccountsService/icons/" + GLib.Environment.get_user_name ();
            if (FileUtils.test (acct_path, FileTest.EXISTS)) {
                new_path = acct_path;
            }
        }

        if (new_path != avatar_path || file_monitor == null) {
            avatar_path = new_path;
            setup_file_monitor ();
        }
    }

    private void setup_file_monitor () {
        if (file_monitor != null) {
            file_monitor.cancel ();
            file_monitor = null;
        }
        if (target_monitor != null) {
            target_monitor.cancel ();
            target_monitor = null;
        }

        string watch_path = avatar_path;
        if (watch_path.length == 0) {
            watch_path = Path.build_filename (GLib.Environment.get_home_dir (), ".face");
        }

        try {
            var file = File.new_for_path (watch_path);
            file_monitor = file.monitor_file (FileMonitorFlags.NONE);
            file_monitor.changed.connect ((f, other_f, event_type) => {
                if (event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                    event_type == FileMonitorEvent.CREATED ||
                    event_type == FileMonitorEvent.DELETED ||
                    event_type == FileMonitorEvent.ATTRIBUTE_CHANGED) {
                    GLib.Idle.add (() => {
                        reload_avatar ();
                        return Source.REMOVE;
                    });
                }
            });

            // If the watched file is a symlink, also monitor the real target file
            if (FileUtils.test (watch_path, FileTest.IS_SYMLINK)) {
                string target = FileUtils.read_link (watch_path);
                if (!Path.is_absolute (target)) {
                    target = Path.build_filename (Path.get_dirname (watch_path), target);
                }
                var target_file = File.new_for_path (target);
                target_monitor = target_file.monitor_file (FileMonitorFlags.NONE);
                target_monitor.changed.connect ((f, other_f, event_type) => {
                    if (event_type == FileMonitorEvent.CHANGES_DONE_HINT ||
                        event_type == FileMonitorEvent.CREATED ||
                        event_type == FileMonitorEvent.DELETED ||
                        event_type == FileMonitorEvent.ATTRIBUTE_CHANGED) {
                        GLib.Idle.add (() => {
                            reload_avatar ();
                            return Source.REMOVE;
                        });
                    }
                });
            }
        } catch (Error e) {
            warning ("AvatarIndicator: Could not setup file monitor: %s", e.message);
        }
    }

    private void update_tooltip () {
        string display_name = "";
        if (accounts_user != null) {
            try {
                display_name = accounts_user.real_name;
            } catch (Error e) {}
        }
        if (display_name.length == 0) {
            display_name = GLib.Environment.get_user_name ();
        }
        set_tooltip_text (display_name);
    }

    private void load_avatar () {
        if (avatar_path.length > 0 && FileUtils.test (avatar_path, FileTest.EXISTS)) {
            try {
                var raw = new Gdk.Pixbuf.from_file (avatar_path);
                int orig_w = raw.get_width ();
                int orig_h = raw.get_height ();
                int max_dim = int.max (orig_w, orig_h);
                // Pre-downscale once to 256x256 using HYPER filter.
                // Eliminates massive CPU resampling on every animation frame.
                if (max_dim > 256) {
                    int sw = (int) ((double) orig_w * 256.0 / (double) max_dim);
                    int sh = (int) ((double) orig_h * 256.0 / (double) max_dim);
                    cached_avatar_pixbuf = raw.scale_simple (sw, sh, Gdk.InterpType.HYPER);
                } else {
                    cached_avatar_pixbuf = raw;
                }
            } catch (Error e) {
                warning ("Failed to load avatar from %s: %s", avatar_path, e.message);
                cached_avatar_pixbuf = null;
            }
        } else {
            cached_avatar_pixbuf = null;
        }
    }

    private void animate_to (double target) {
        target_progress = target;
        start_progress = current_progress;
        anim_start_time = 0;
        // 340ms spring bloom for organic expansion; 300ms bouncy spring evasion for docking
        current_anim_duration_us = (target < start_progress) ? 340000 : 300000;

        // When expanding, immediately ensure full bounds so spring overshoot is not clipped
        if (target < start_progress) {
            set_size_request (EXPANDED_WIDTH, EXPANDED_HEIGHT);
            draw_area.set_size_request (EXPANDED_WIDTH, EXPANDED_HEIGHT);
        }

        if (tick_id == 0) {
            tick_id = add_tick_callback (on_tick);
        }
    }

    private bool on_tick (Gtk.Widget widget, Gdk.FrameClock clock) {
        int64 now = clock.get_frame_time ();
        if (anim_start_time == 0) {
            anim_start_time = now;
        }

        double elapsed = (double) (now - anim_start_time) / (double) current_anim_duration_us;
        if (elapsed >= 1.0) {
            current_progress = target_progress;
            tick_id = 0;
            int end_w = target_progress > 0.5 ? 37 : EXPANDED_WIDTH;
            int end_h = target_progress > 0.5 ? 36 : EXPANDED_HEIGHT;
            set_size_request (end_w, end_h);
            draw_area.set_size_request (end_w, end_h);
            draw_area.queue_draw ();
            pointing_rect_changed ();
            int new_margin = get_recommended_margin_end ();
            if (new_margin != last_emitted_margin_end) {
                last_emitted_margin_end = new_margin;
                margin_end_changed (new_margin);
            }
            int new_offset = get_recommended_content_offset ();
            if (new_offset != last_emitted_content_offset) {
                last_emitted_content_offset = new_offset;
                content_offset_changed (new_offset);
            }
            return Source.REMOVE;
        }

        // Non-linear organic physics:
        // When expanding (target < start): spring bloom with organic momentum and subtle overshoot (c = 1.55)
        // When shrinking (target > start): lively spring dock with elastic bounce and cushion (c = 1.60)
        double s = elapsed - 1.0;
        double c = (target_progress < start_progress) ? 1.55 : 1.60;
        double ease = 1.0 + (c + 1.0) * s * s * s + c * s * s;

        current_progress = start_progress + (target_progress - start_progress) * ease;

        draw_area.queue_draw ();
        pointing_rect_changed ();
        int new_margin = get_recommended_margin_end ();
        if (new_margin != last_emitted_margin_end) {
            last_emitted_margin_end = new_margin;
            margin_end_changed (new_margin);
        }
        int new_offset = get_recommended_content_offset ();
        if (new_offset != last_emitted_content_offset) {
            last_emitted_content_offset = new_offset;
            content_offset_changed (new_offset);
        }
        return Source.CONTINUE;
    }

    /**
     * Morphing geometry:
     * Seamlessly interpolates between an expanded circle (blending with the 5px screen corner)
     * and a compact squircle island (28x28 with 9px corner radius).
     */
    private void draw_morph_path (Cairo.Context cr, double width, double cx, double cy, double w, double h, double r, double k) {
        double delta_x = double.max (0.0, w / 2.0 - r);
        double delta_y = double.max (0.0, h / 2.0 - r);

        // Blending into top-right corner of screen in expanded mode
        if (k > 0.001 && cy < r && (width - cx) < r) {
            double sin_val = -cy / r;
            if (sin_val < -1.0) sin_val = -1.0;
            if (sin_val > 0.0) sin_val = 0.0;
            double theta_top = Math.asin (sin_val);

            double cos_val = (width - cx) / r;
            if (cos_val < 0.0) cos_val = 0.0;
            if (cos_val > 1.0) cos_val = 1.0;
            double theta_right = -Math.acos (cos_val);

            // Arc clockwise from theta_right around bottom and left to theta_top
            cr.arc (cx, cy, r, theta_right, 2.0 * Math.PI + theta_top);

            const int STEPS = 16;
            const double CORNER_R = 5.0;
            double corner_cx = width - CORNER_R;
            double corner_cy = CORNER_R;

            double x_top_intersect = cx + r * Math.cos (theta_top);
            double y_right_intersect = cy + r * Math.sin (theta_right);

            for (int i = 1; i <= STEPS; i++) {
                double s = (double) i / (double) STEPS;
                double th = theta_top + s * (theta_right - theta_top);
                double px_circ = cx + r * Math.cos (th);
                double py_circ = cy + r * Math.sin (th);

                double px_corner, py_corner;
                if (s <= 0.05) {
                    double u = s / 0.05;
                    px_corner = x_top_intersect + u * (corner_cx - x_top_intersect);
                    py_corner = 0.0;
                } else if (s < 0.85) {
                    double u = (s - 0.05) / (0.85 - 0.05);
                    double alpha = -Math.PI / 2.0 + u * (Math.PI / 2.0);
                    px_corner = corner_cx + CORNER_R * Math.cos (alpha);
                    py_corner = corner_cy + CORNER_R * Math.sin (alpha);
                } else {
                    double u = (s - 0.85) / (1.0 - 0.85);
                    px_corner = width;
                    py_corner = corner_cy + u * (y_right_intersect - corner_cy);
                }

                double px = px_circ + k * (px_corner - px_circ);
                double py = py_circ + k * (py_corner - py_circ);
                cr.line_to (px, py);
            }
            cr.close_path ();
            return;
        }

        // Standard rounded rectangle / squircle (4 continuous arcs connected clockwise)
        double ctr_x = cx + delta_x;
        double ctr_y = cy - delta_y;
        double cbr_x = cx + delta_x;
        double cbr_y = cy + delta_y;
        double cbl_x = cx - delta_x;
        double cbl_y = cy + delta_y;
        double ctl_x = cx - delta_x;
        double ctl_y = cy - delta_y;

        cr.new_sub_path ();
        cr.arc (ctr_x, ctr_y, r, -Math.PI / 2.0, 0.0);
        cr.arc (cbr_x, cbr_y, r, 0.0, Math.PI / 2.0);
        cr.arc (cbl_x, cbl_y, r, Math.PI / 2.0, Math.PI);
        cr.arc (ctl_x, ctl_y, r, Math.PI, 3.0 * Math.PI / 2.0);
        cr.close_path ();
    }

    private bool on_draw (Gtk.Widget widget, Cairo.Context cr) {
        render_avatar (cr, widget.get_allocated_width (), widget.get_scale_factor ());
        return true;
    }

    public void render_avatar (Cairo.Context cr, int width, int scale_factor = 1) {
        double p = current_progress;
        double p_norm = double.max (0.0, double.min (1.0, p));

        // Two-stage organic animation:
        // When shrinking (0 -> 1): first corner rounds off (0.0 -> 0.28), then morphs into dock (0.16 -> 1.0)
        // When expanding (1 -> 0): blooms with spring overshoot (1.0 -> 0.16), then corner squares off (0.28 -> 0.0)
        const double P_CORNER_END = 0.28;
        const double P_CIRC_START = 0.16;

        double k = 0.0;
        if (p_norm < P_CORNER_END) {
            double u = p_norm / P_CORNER_END;
            k = 0.5 * (1.0 + Math.cos (Math.PI * u));
        }

        double p_circ;
        if (p <= P_CIRC_START) {
            p_circ = (p < 0.0) ? (p / (1.0 - P_CIRC_START)) : 0.0;
        } else {
            p_circ = (p - P_CIRC_START) / (1.0 - P_CIRC_START);
        }

        // Outer island capsule geometry:
        // Expanded: 65x65, R = 32.5, cx = width - 28.0, cy = 24.0
        // Compact: 28x28, R = 9.0, cx = width - 18.0, cy = 18.0
        double outer_w = EXPANDED_W + (COMPACT_W - EXPANDED_W) * p_circ;
        double outer_h = EXPANDED_H + (COMPACT_H - EXPANDED_H) * p_circ;
        double outer_r = EXPANDED_R + (COMPACT_R - EXPANDED_R) * p_circ;
        double cx = (double) width - (EXPANDED_OFFSET_X + (COMPACT_OFFSET_X - EXPANDED_OFFSET_X) * p_circ);
        double cy = EXPANDED_OFFSET_Y + (COMPACT_OFFSET_Y - EXPANDED_OFFSET_Y) * p_circ;

        double p_fade = 1.0 - p_norm;
        double fade_capped = double.max (0.0, double.min (1.0, p_fade));
        double circ_capped = double.max (0.0, double.min (1.0, p_circ));

        // 1. Multi-tier tactile drop shadow (ONLY in expanded mode)
        if (fade_capped > 0.02) {
            cr.save ();
            // Layer 1A: Soft ambient spread
            double s1_cy = cy + 4.5;
            double s1_inner = outer_r * 0.60;
            double s1_outer = outer_r + 12.0;
            var drop_pat1 = new Cairo.Pattern.radial (cx, s1_cy, s1_inner, cx, s1_cy, s1_outer);
            drop_pat1.add_color_stop_rgba (0.0, 0.0, 0.0, 0.0, 0.24 * fade_capped);
            drop_pat1.add_color_stop_rgba (0.4, 0.0, 0.0, 0.0, 0.13 * fade_capped);
            drop_pat1.add_color_stop_rgba (0.8, 0.0, 0.0, 0.0, 0.03 * fade_capped);
            drop_pat1.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (drop_pat1);
            cr.arc (cx, s1_cy, s1_outer, 0, 2.0 * Math.PI);
            cr.fill ();

            // Layer 1B: Tight contact ambient occlusion shadow
            double s2_cy = cy + 2.5;
            double s2_inner = outer_r * 0.85;
            double s2_outer = outer_r + 4.0;
            var drop_pat2 = new Cairo.Pattern.radial (cx, s2_cy, s2_inner, cx, s2_cy, s2_outer);
            drop_pat2.add_color_stop_rgba (0.0, 0.0, 0.0, 0.0, 0.38 * fade_capped);
            drop_pat2.add_color_stop_rgba (0.5, 0.0, 0.0, 0.0, 0.16 * fade_capped);
            drop_pat2.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.0);
            cr.set_source (drop_pat2);
            cr.arc (cx, s2_cy, s2_outer, 0, 2.0 * Math.PI);
            cr.fill ();
            cr.restore ();
        }

        // 2. Container Podlozhka (Background underneath avatar)
        if (circ_capped > 0.02) {
            var toplevel = get_toplevel ();
            var ctx = (toplevel != null) ? toplevel.get_style_context () : null;
            bool is_color_light = (ctx != null && ctx.has_class ("color-light"));
            bool is_translucent = (ctx != null && ctx.has_class ("translucent"));
            bool is_maximized = (ctx != null && ctx.has_class ("maximized"));
            bool is_no_frost = (ctx != null && ctx.has_class ("no-frost"));

            double bg_r, bg_g, bg_b, bg_a;
            if (is_color_light) {
                // Light wallpaper or light-mode solid state (white island)
                if (is_no_frost) {
                    if (is_hovered) {
                        bg_r = 242.0 / 255.0; bg_g = 242.0 / 255.0; bg_b = 244.0 / 255.0; bg_a = 1.0;
                    } else {
                        bg_r = 1.0; bg_g = 1.0; bg_b = 1.0; bg_a = 1.0;
                    }
                } else if (is_hovered) {
                    bg_r = 1.0; bg_g = 1.0; bg_b = 1.0; bg_a = 0.85;
                } else {
                    bg_r = 1.0; bg_g = 1.0; bg_b = 1.0; bg_a = 0.65;
                }
            } else if (is_maximized || is_translucent) {
                // Dark translucent & maximized state (authentic Marble dark frosted glass or solid opaque)
                if (is_hovered) {
                    bg_r = 44.0 / 255.0; bg_g = 44.0 / 255.0; bg_b = 46.0 / 255.0; bg_a = is_no_frost ? 1.0 : 0.85;
                } else {
                    bg_r = 28.0 / 255.0; bg_g = 28.0 / 255.0; bg_b = 30.0 / 255.0; bg_a = is_no_frost ? 1.0 : 0.68;
                }
            } else {
                // Transparent wallpaper state (matching .taskbar-item and #datetime/entry)
                if (is_hovered) {
                    bg_r = 1.0; bg_g = 1.0; bg_b = 1.0; bg_a = 0.14;
                } else {
                    bg_r = 1.0; bg_g = 1.0; bg_b = 1.0; bg_a = 0.08;
                }
            }

            cr.save ();
            draw_morph_path (cr, (double) width, cx, cy, outer_w, outer_h, outer_r, k);
            cr.set_source_rgba (bg_r, bg_g, bg_b, bg_a * circ_capped);
            cr.fill ();
            cr.restore ();
        }

        // 3. Avatar Clip & Image Render (100% container fill, repeating container squircle shape)
        cr.save ();
        draw_morph_path (cr, (double) width, cx, cy, outer_w, outer_h, outer_r, k);
        cr.clip ();

        if (scale_factor < 1) {
            scale_factor = 1;
        }
        // Natural avatar scaling: 100% in compact state, 110% (1.10x) in expanded state
        double zoom_mult = 1.0 + 0.10 * fade_capped;
        double img_size = double.max (outer_w * zoom_mult, 16.0);

        if (cached_avatar_pixbuf != null) {
            int sw = cached_avatar_pixbuf.get_width ();
            int sh = cached_avatar_pixbuf.get_height ();
            int min_dim = int.min (sw, sh);
            cr.save ();
            cr.translate (cx, cy);
            double s_factor = img_size / (double) min_dim;
            cr.scale (s_factor, s_factor);
            Gdk.cairo_set_source_pixbuf (cr, cached_avatar_pixbuf, -sw / 2.0, -sh / 2.0);
            cr.paint ();
            cr.restore ();
        } else {
            cr.set_source_rgba (0.16, 0.20, 0.28, 0.95);
            cr.paint ();

            try {
                var theme = Gtk.IconTheme.get_default ();
                int icon_sz = (int) double.max (outer_w - 6.0, 10.0);
                var icon = theme.load_icon_for_scale ("avatar-default-symbolic", icon_sz, scale_factor, Gtk.IconLookupFlags.FORCE_SYMBOLIC);
                cr.save ();
                cr.translate (cx - (icon_sz / 2.0), cy - (icon_sz / 2.0));
                cr.scale (1.0 / (double) scale_factor, 1.0 / (double) scale_factor);
                Gdk.cairo_set_source_pixbuf (cr, icon, 0, 0);
                cr.paint ();
                cr.restore ();
            } catch (Error e) {
            }
        }

        // 4. Volumetric "3D Enamel / Glass Badge" Lighting Overlays (ONLY in expanded mode)
        if (fade_capped > 0.05) {
            // Light source direction: ~135 degrees (from top-left)
            const double LIGHT_ANGLE = -Math.PI * 0.75;
            double lx = Math.cos (LIGHT_ANGLE);
            double ly = Math.sin (LIGHT_ANGLE);

            // User-tuned parameters: vol: 65%, glare: 77%, rim: 42%, rim_width: 0.6px
            const double VOL_MULT = 0.65;
            const double GLARE_MULT = 0.77;
            const double RIM_ALPHA = 0.42;
            const double RIM_WIDTH = 0.6;

            // Layer A: Global Spherical Diffuse Volume (Top-left warm highlight, bottom-right deep ambient shadow)
            var sph_pat = new Cairo.Pattern.linear (
                cx + lx * outer_r, cy + ly * outer_r,
                cx - lx * outer_r, cy - ly * outer_r
            );
            sph_pat.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.28 * VOL_MULT * fade_capped);
            sph_pat.add_color_stop_rgba (0.35, 1.0, 1.0, 1.0, 0.07 * VOL_MULT * fade_capped);
            sph_pat.add_color_stop_rgba (0.65, 0.0, 0.0, 0.0, 0.03 * VOL_MULT * fade_capped);
            sph_pat.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.34 * VOL_MULT * fade_capped);
            cr.set_source (sph_pat);
            cr.paint ();

            // Layer B: Convex Vignette (Curved spherical depth gradient towards the perimeter)
            var vig_pat = new Cairo.Pattern.radial (
                cx - outer_r * 0.15, cy - outer_r * 0.20, outer_r * 0.30,
                cx, cy, outer_r
            );
            vig_pat.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.06 * VOL_MULT * fade_capped);
            vig_pat.add_color_stop_rgba (0.55, 0.0, 0.0, 0.0, 0.0);
            vig_pat.add_color_stop_rgba (0.85, 0.0, 0.0, 0.0, 0.12 * VOL_MULT * fade_capped);
            vig_pat.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, 0.38 * VOL_MULT * fade_capped);
            cr.set_source (vig_pat);
            cr.paint ();

            // Layer C: Primary Glossy Specular Dome Reflection (Elliptical glass glare in upper hemisphere)
            cr.save ();
            double glare_cx = cx - outer_r * 0.10;
            double glare_cy = cy - outer_r * 0.38;
            double glare_rx = outer_r * 0.68;
            double glare_ry = outer_r * 0.38;
            cr.translate (glare_cx, glare_cy);
            cr.scale (glare_rx, glare_ry);
            var glare_pat = new Cairo.Pattern.radial (0.0, -0.1, 0.0, 0.0, 0.0, 1.0);
            glare_pat.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.50 * GLARE_MULT * fade_capped);
            glare_pat.add_color_stop_rgba (0.3, 1.0, 1.0, 1.0, 0.30 * GLARE_MULT * fade_capped);
            glare_pat.add_color_stop_rgba (0.65, 1.0, 1.0, 1.0, 0.07 * GLARE_MULT * fade_capped);
            glare_pat.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.0);
            cr.set_source (glare_pat);
            cr.arc (0.0, 0.0, 1.0, 0, 2.0 * Math.PI);
            cr.fill ();
            cr.restore ();

            // Layer D: Secondary Soft Fill Glare (Lower hemisphere subtle bounce)
            cr.save ();
            double fill_cx = cx + outer_r * 0.18;
            double fill_cy = cy + outer_r * 0.45;
            double fill_rx = outer_r * 0.48;
            double fill_ry = outer_r * 0.22;
            cr.translate (fill_cx, fill_cy);
            cr.scale (fill_rx, fill_ry);
            var fill_pat = new Cairo.Pattern.radial (0.0, 0.0, 0.0, 0.0, 0.0, 1.0);
            fill_pat.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, 0.09 * GLARE_MULT * fade_capped);
            fill_pat.add_color_stop_rgba (0.6, 1.0, 1.0, 1.0, 0.03 * GLARE_MULT * fade_capped);
            fill_pat.add_color_stop_rgba (1.0, 1.0, 1.0, 1.0, 0.0);
            cr.set_source (fill_pat);
            cr.arc (0.0, 0.0, 1.0, 0, 2.0 * Math.PI);
            cr.fill ();
            cr.restore ();

            // Layer E: Delicate Tactile Rim Bevel (Soft edge chamfer that catches light naturally)
            cr.save ();
            draw_morph_path (cr, (double) width, cx, cy, outer_w - 0.8, outer_h - 0.8, double.max (outer_r - 0.4, 0.5), k);
            var rim_pat = new Cairo.Pattern.linear (
                cx + lx * outer_r, cy + ly * outer_r,
                cx - lx * outer_r, cy - ly * outer_r
            );
            rim_pat.add_color_stop_rgba (0.0, 1.0, 1.0, 1.0, RIM_ALPHA * fade_capped); // Crisp ultra-thin highlight
            rim_pat.add_color_stop_rgba (0.35, 1.0, 1.0, 1.0, (RIM_ALPHA * 0.35) * fade_capped);
            rim_pat.add_color_stop_rgba (0.65, 0.0, 0.0, 0.0, 0.02 * fade_capped);
            rim_pat.add_color_stop_rgba (1.0, 0.0, 0.0, 0.0, (RIM_ALPHA * 0.65) * fade_capped); // Grounding shadow
            cr.set_source (rim_pat);
            cr.set_line_width (RIM_WIDTH);
            cr.stroke ();
            cr.restore ();
        }

        cr.restore (); // restore from avatar clip

        // 5. Container Border Stroke (Stroked directly on top of the avatar in compact mode)
        if (circ_capped > 0.02) {
            var toplevel = get_toplevel ();
            var ctx = (toplevel != null) ? toplevel.get_style_context () : null;
            bool is_color_light = (ctx != null && ctx.has_class ("color-light"));
            bool is_translucent = (ctx != null && ctx.has_class ("translucent"));
            bool is_maximized = (ctx != null && ctx.has_class ("maximized"));

            double bdr_r, bdr_g, bdr_b, bdr_a;
            if (is_color_light) {
                bdr_r = 0.0; bdr_g = 0.0; bdr_b = 0.0; bdr_a = is_hovered ? 0.15 : 0.10;
            } else if (is_maximized || is_translucent) {
                bdr_r = 1.0; bdr_g = 1.0; bdr_b = 1.0; bdr_a = is_hovered ? 0.24 : 0.16;
            } else {
                bdr_r = 1.0; bdr_g = 1.0; bdr_b = 1.0; bdr_a = is_hovered ? 0.20 : 0.12;
            }

            // Hover highlight overlay
            if (is_hovered) {
                cr.save ();
                draw_morph_path (cr, (double) width, cx, cy, outer_w, outer_h, outer_r, k);
                cr.set_source_rgba (1.0, 1.0, 1.0, 0.14 * circ_capped);
                cr.fill ();
                cr.restore ();
            }

            // 1px container border stroke
            cr.save ();
            double stroke_w = outer_w - 1.0;
            double stroke_h = outer_h - 1.0;
            double stroke_r = double.max (outer_r - 0.5, 0.5);
            draw_morph_path (cr, (double) width, cx, cy, stroke_w, stroke_h, stroke_r, k);
            cr.set_line_width (1.0);
            cr.set_source_rgba (bdr_r, bdr_g, bdr_b, bdr_a * circ_capped);
            cr.stroke ();
            cr.restore ();
        }
    }

    public Gdk.Rectangle get_avatar_pointing_rect () {
        int w = get_allocated_width ();
        if (w <= 0) {
            w = 90;
        }

        double cx;
        double y_bottom;

        if (_is_compact && tick_id == 0) {
            cx = (double) w - COMPACT_OFFSET_X;
            y_bottom = 36.0;
        } else {
            double p = current_progress;
            double p_norm = double.max (0.0, double.min (1.0, p));
            const double P_CIRC_START = 0.16;
            double p_circ;
            if (p <= P_CIRC_START) {
                p_circ = (p < 0.0) ? (p / (1.0 - P_CIRC_START)) : 0.0;
            } else {
                p_circ = (p - P_CIRC_START) / (1.0 - P_CIRC_START);
            }

            cx = (double) w - (EXPANDED_OFFSET_X + (COMPACT_OFFSET_X - EXPANDED_OFFSET_X) * p_circ);
            y_bottom = 56.5 + (36.0 - 56.5) * p_norm;
        }

        return Gdk.Rectangle () {
            x = (int) Math.round (cx) - 1,
            y = (int) Math.round (y_bottom) - 1,
            width = 2,
            height = 1
        };
    }

    public int get_recommended_margin_end () {
        double p = current_progress;
        const double P_CIRC_START = 0.16;
        double p_circ;
        if (p <= P_CIRC_START) {
            p_circ = (p < 0.0) ? (p / (1.0 - P_CIRC_START)) : 0.0;
        } else {
            p_circ = (p - P_CIRC_START) / (1.0 - P_CIRC_START);
        }

        // In compact mode:
        // Island left edge is at width - 32px (32px from screen edge).
        // Nearest indicator in right_menubar has 0px CSS margin.
        // With margin_end = 36px, the indicator's right edge is at 36px from screen edge.
        // Gap = 36 - 32 = 4px (exact 4px matching all other inter-pill spacings & vertical margins).
        // In expanded mode:
        // Avatar circle left edge is at width - 60.5px (cx = width - 28.0, R = 32.5).
        // With expanded_margin = 40.0px, nearest indicator right edge is at 40px from screen edge.
        // The island capsule podlozhka extends deeply under the avatar circle so its rounded end
        // is 100% hidden under the avatar with zero corners sticking out.
        double compact_margin = 37.0;
        double expanded_margin = 40.0;
        return (int) Math.round (expanded_margin + (compact_margin - expanded_margin) * p_circ);
    }

    public int get_recommended_content_offset () {
        double p = current_progress;
        double p_norm = double.max (0.0, double.min (1.0, p));
        // Dynamically shifts the rightmost indicator content leftward by 18px in expanded mode
        // (plus 8px baseline margin_end = 26px total shift from avatar)
        // so date/time/blue dot never slide under the avatar and are 100% visible with a comfortable margin,
        // while smoothly returning to 0 in compact mode for pristine symmetrical margins.
        return (int) Math.round (18.0 * (1.0 - p_norm));
    }

    public int get_current_width () {
        if (_is_compact && tick_id == 0) {
            return 37;
        }
        return EXPANDED_WIDTH;
    }

    public int get_current_height () {
        if (_is_compact && tick_id == 0) {
            return 37;
        }
        return EXPANDED_HEIGHT;
    }

    public bool is_point_inside (double x, double y) {
        int w = get_allocated_width ();
        if (w <= 0) {
            w = get_current_width ();
        }

        double p = current_progress;
        const double P_CIRC_START = 0.16;
        double p_circ;
        if (p <= P_CIRC_START) {
            p_circ = (p < 0.0) ? (p / (1.0 - P_CIRC_START)) : 0.0;
        } else {
            p_circ = (p - P_CIRC_START) / (1.0 - P_CIRC_START);
        }

        double outer_w = EXPANDED_W + (COMPACT_W - EXPANDED_W) * p_circ;
        double outer_h = EXPANDED_H + (COMPACT_H - EXPANDED_H) * p_circ;
        double outer_r = EXPANDED_R + (COMPACT_R - EXPANDED_R) * p_circ;
        double cx = (double) w - (EXPANDED_OFFSET_X + (COMPACT_OFFSET_X - EXPANDED_OFFSET_X) * p_circ);
        double cy = EXPANDED_OFFSET_Y + (COMPACT_OFFSET_Y - EXPANDED_OFFSET_Y) * p_circ;

        if (x < 0 || x > w || y < 0) {
            return false;
        }

        double delta_x = double.max (0.0, outer_w / 2.0 - outer_r);
        double delta_y = double.max (0.0, outer_h / 2.0 - outer_r);

        double abs_dx = Math.fabs (x - cx);
        double abs_dy = Math.fabs (y - cy);

        // Outside outer bounding box (+1.5px leeway)
        if (abs_dx > (outer_w / 2.0 + 1.5) || abs_dy > (outer_h / 2.0 + 1.5)) {
            return false;
        }

        // Inside corner region
        if (abs_dx > delta_x && abs_dy > delta_y) {
            double cdx = abs_dx - delta_x;
            double cdy = abs_dy - delta_y;
            return (cdx * cdx + cdy * cdy) <= ((outer_r + 1.5) * (outer_r + 1.5));
        }

        return true;
    }
}

public class Wingpanel.Widgets.AvatarIndicator : Wingpanel.Indicator {
    private AvatarWidget display_widget;
    private Gtk.Box? popover_content = null;
    private unowned Services.PopoverManager? popover_manager = null;

    public AvatarIndicator () {
        Object (
            code_name: Wingpanel.Indicator.SESSION
        );
    }

    public bool is_pointer_in_panel { get; private set; default = false; }

    private bool is_avatar_popover_open () {
        return popover_manager != null &&
               popover_manager.current_indicator != null &&
               popover_manager.current_indicator.base_indicator == this;
    }

    private bool _force_expanded = false;

    public void set_force_expanded (bool force) {
        if (_force_expanded != force) {
            _force_expanded = force;
            display_widget.is_compact = _force_expanded ? false : Services.BackgroundManager.get_default ().get_is_compact ();
            display_widget.redraw_avatar ();
        }
    }

    public void set_pointer_in_panel (bool in_panel) {
        this.is_pointer_in_panel = in_panel;
    }

    public void set_popover_manager (Services.PopoverManager pm) {
        this.popover_manager = pm;
        pm.notify["current-indicator"].connect (() => {
            display_widget.is_compact = _force_expanded ? false : Services.BackgroundManager.get_default ().get_is_compact ();
            display_widget.redraw_avatar ();
        });
    }

    construct {
        visible = true;
        display_widget = new AvatarWidget ();

        Idle.add (() => {
            display_widget.is_compact = _force_expanded ? false : Services.BackgroundManager.get_default ().get_is_compact ();
            return Source.REMOVE;
        });

        // Listen for compact mode trigger from BackgroundManager
        Services.BackgroundManager.get_default ().compact_changed.connect ((compact) => {
            display_widget.is_compact = _force_expanded ? false : compact;
        });
    }

    public override Gtk.Widget get_display_widget () {
        return display_widget;
    }

    public override Gtk.Widget? get_widget () {
        if (popover_content == null) {
            popover_content = build_popover ();
        }
        return popover_content;
    }

    public override void opened () {
    }

    public override void closed () {
    }

    private Gtk.Button create_menu_item (string label_text, string icon_name) {
        return new AvatarMenuButton (label_text, icon_name);
    }

    private static bool is_russian_locale () {
        foreach (unowned string lang in GLib.Intl.get_language_names ()) {
            if (lang == "C" || lang == "POSIX") {
                break;
            }
            if (lang.has_prefix ("ru")) {
                return true;
            }
            if (lang.has_prefix ("en")) {
                return false;
            }
        }
        return false;
    }

    private static string tr (string en, string ru) {
        return is_russian_locale () ? ru : en;
    }

    private Gtk.Box build_popover () {
        var menu_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true
        };

        var lock_btn = create_menu_item (tr ("Lock", "Заблокировать"), "system-lock-screen-symbolic");
        lock_btn.clicked.connect (() => {
            close ();
            spawn ("dm-tool lock || loginctl lock-session");
        });

        var suspend_btn = create_menu_item (tr ("Suspend", "Ждущий режим"), "system-suspend-symbolic");
        suspend_btn.clicked.connect (() => {
            close ();
            try {
                var conn = Bus.get_sync (BusType.SYSTEM);
                conn.call_sync (
                    "org.freedesktop.login1",
                    "/org/freedesktop/login1",
                    "org.freedesktop.login1.Manager",
                    "Suspend",
                    new Variant ("(b)", true),
                    null,
                    DBusCallFlags.NONE,
                    -1
                );
            } catch (Error e) {
                spawn ("systemctl suspend");
            }
        });

        var logout_btn = create_menu_item (tr ("Log Out…", "Завершить сеанс…"), "system-log-out-symbolic");
        logout_btn.clicked.connect (() => {
            close ();
            GLib.Idle.add (() => {
                open_end_session_dialog (0);
                return Source.REMOVE;
            });
        });

        var shutdown_btn = create_menu_item (tr ("Shut Down…", "Выключить…"), "system-shutdown-symbolic");
        shutdown_btn.clicked.connect (() => {
            close ();
            GLib.Idle.add (() => {
                open_end_session_dialog (2);
                return Source.REMOVE;
            });
        });

        menu_box.add (lock_btn);
        menu_box.add (suspend_btn);
        menu_box.add (new Gtk.Separator (Gtk.Orientation.HORIZONTAL) {
            margin_top = 3,
            margin_bottom = 3
        });
        menu_box.add (logout_btn);
        menu_box.add (shutdown_btn);

        menu_box.show_all ();
        return menu_box;
    }

    private void open_end_session_dialog (uint32 type) {
        try {
            var conn = Bus.get_sync (BusType.SESSION);
            var builder = new VariantBuilder (new VariantType ("(uuuao)"));
            builder.add ("u", type);
            builder.add ("u", (uint32) 0);
            builder.add ("u", (uint32) 0);
            builder.open (new VariantType ("ao"));
            builder.close ();
            conn.call.begin (
                "io.elementary.wingpanel.session.EndSessionDialog",
                "/io/elementary/wingpanel/session/EndSessionDialog",
                "io.elementary.wingpanel.session.EndSessionDialog",
                "Open",
                builder.end (),
                null,
                DBusCallFlags.NONE,
                -1,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error e) {
                        warning ("EndSessionDialog error: %s", e.message);
                        if (type == 0) {
                            fallback_logout ();
                        } else {
                            fallback_shutdown ();
                        }
                    }
                }
            );
        } catch (Error e) {
            warning ("EndSessionDialog call failed: %s", e.message);
            if (type == 0) {
                fallback_logout ();
            } else {
                fallback_shutdown ();
            }
        }
    }

    private void fallback_logout () {
        try {
            var conn = Bus.get_sync (BusType.SESSION);
            conn.call.begin (
                "org.gnome.SessionManager",
                "/org/gnome/SessionManager",
                "org.gnome.SessionManager",
                "Logout",
                new Variant ("(u)", (uint32) 1),
                null,
                DBusCallFlags.NONE,
                -1,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error err) {
                        spawn ("loginctl terminate-user " + GLib.Environment.get_user_name ());
                    }
                }
            );
        } catch (Error err) {
            spawn ("loginctl terminate-user " + GLib.Environment.get_user_name ());
        }
    }

    private void fallback_shutdown () {
        try {
            var conn = Bus.get_sync (BusType.SYSTEM);
            conn.call.begin (
                "org.freedesktop.login1",
                "/org/freedesktop/login1",
                "org.freedesktop.login1.Manager",
                "PowerOff",
                new Variant ("(b)", true),
                null,
                DBusCallFlags.NONE,
                -1,
                null,
                (obj, res) => {
                    try {
                        conn.call.end (res);
                    } catch (Error err) {
                        spawn ("systemctl poweroff");
                    }
                }
            );
        } catch (Error err) {
            spawn ("systemctl poweroff");
        }
    }

    private void spawn (string cmd) {
        try {
            GLib.Process.spawn_command_line_async (cmd);
        } catch (Error e) {
            warning ("Failed to execute %s: %s", cmd, e.message);
        }
    }
}

private class Wingpanel.Widgets.AvatarMenuButton : Gtk.Button {
    static construct {
        set_css_name ("modelbutton");
    }

    public AvatarMenuButton (string label_text, string icon_name) {
        Object (
            relief: Gtk.ReliefStyle.NONE,
            hexpand: true
        );
        get_style_context ().add_class ("flat");

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = true,
            valign = Gtk.Align.CENTER
        };

        var img = new Gtk.Image.from_icon_name (icon_name, Gtk.IconSize.MENU) {
            valign = Gtk.Align.CENTER
        };
        var lbl = new Gtk.Label (label_text) {
            xalign = 0.0f,
            hexpand = true,
            valign = Gtk.Align.CENTER
        };

        box.add (img);
        box.add (lbl);
        add (box);
    }
}
