/*
 * Copyright 2011-2020 elementary, Inc. (https://elementary.io)
 *
 * This program is free software; you can redistribute it and/or
 * modify it under the terms of the GNU General Public
 * License as published by the Free Software Foundation; either
 * version 2 of the License, or (at your option) any later version.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * General Public License for more details.
 *
 * You should have received a copy of the GNU General Public
 * License along with this program; if not, write to the
 * Free Software Foundation, Inc., 51 Franklin Street, Fifth Floor,
 * Boston, MA 02110-1301 USA.
 */

public class Wingpanel.Widgets.Panel : Gtk.EventBox {
    private static Settings panel_settings = new Settings ("io.elementary.desktop.wingpanel");

    public Services.PopoverManager popover_manager { get; construct; }

    private IndicatorBar right_menubar;
    private IndicatorBar left_menubar;
    private IndicatorBar center_menubar;
    public TaskbarWidget taskbar { get; private set; }
    public TrayWidget tray { get; private set; }
    public AvatarIndicator avatar_indicator { get; private set; }
    public IndicatorEntry avatar_entry { get; private set; }
    private Gtk.Overlay overlay;
    private Gtk.Box bar_box;
    private Gtk.Revealer left_revealer;
    private Gtk.Revealer right_revealer;
    private Gtk.Revealer avatar_revealer;
    private Gtk.Box right_group_box;
    private bool smart_hide_enabled = false;
    private bool current_overlapping = false;
    public signal void hide_state_changed ();

    private IndicatorEntry? datetime_entry = null;
    private int monitor_w = 0;
    private int monitor_h = 0;
    private const double ASPECT_RATIO_WIDE_THRESHOLD = 99.0;

    private unowned Gtk.StyleContext style_context;
    private Gtk.CssProvider? style_provider = null;
    private Gtk.CssProvider? user_css_provider = null;
    private FileMonitor? user_css_monitor = null;

    private Gtk.GestureMultiPress gesture_controller;
    private Gtk.EventControllerScroll scroll_controller;
    private double current_scroll_delta = 0;
    private bool last_was_color_light = true;
    private GLib.Settings? iface_settings = null;
    private Services.BackgroundState last_bg_state = Services.BackgroundState.DARK;

    public Panel (Services.PopoverManager popover_manager) {
        Object (popover_manager : popover_manager);
    }

    class construct {
        set_css_name ("panel");
    }

    construct {
        height_request = 70;
        hexpand = true;
        vexpand = true;
        valign = START;

        left_menubar = new IndicatorBar () {
            halign = START,
            valign = CENTER,
            margin_start = 4
        };

        taskbar = new TaskbarWidget ();
        left_menubar.add (taskbar);

        tray = new TrayWidget ();

        center_menubar = new IndicatorBar () {
            halign = CENTER,
            valign = CENTER,
            spacing = 4
        };

        right_menubar = new IndicatorBar () {
            halign = END,
            valign = CENTER,
            spacing = 4,
            margin_end = 70
        };

        bar_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            height_request = 36,
            valign = START
        };
        bar_box.get_style_context ().add_class ("panel-bar");

        var left_group_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            height_request = 36
        };
        left_group_box.pack_start (left_menubar, false, false, 0);

        left_revealer = new Gtk.Revealer () {
            child = left_group_box,
            transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN,
            transition_duration = 180,
            reveal_child = true,
            valign = START
        };
        bar_box.pack_start (left_revealer, false, false, 0);
        bar_box.set_center_widget (center_menubar);

        tray.valign = CENTER;
        right_group_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            height_request = 36
        };
        right_group_box.pack_start (tray, false, false, 0);
        right_group_box.pack_start (right_menubar, false, false, 0);
        right_revealer = new Gtk.Revealer () {
            child = right_group_box,
            transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN,
            transition_duration = 180,
            reveal_child = true,
            valign = START
        };
        bar_box.pack_end (right_revealer, false, false, 0);

        overlay = new Gtk.Overlay ();
        overlay.add (bar_box);

        avatar_indicator = new AvatarIndicator ();
        avatar_indicator.set_popover_manager (popover_manager);
        avatar_entry = new IndicatorEntry (avatar_indicator, popover_manager);
        avatar_revealer = new Gtk.Revealer () {
            child = avatar_entry,
            transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN,
            transition_duration = 180,
            reveal_child = true,
            halign = Gtk.Align.END,
            valign = Gtk.Align.START
        };
        overlay.add_overlay (avatar_revealer);

        AvatarWidget? av_widget = avatar_indicator.get_display_widget () as AvatarWidget;
        if (av_widget != null) {
            av_widget.margin_end_changed.connect ((new_margin) => {
                if (right_menubar.margin_end != new_margin) right_menubar.margin_end = new_margin;
            });
            av_widget.content_offset_changed.connect ((offset) => {
                update_end_indicator_offset ();
            });
            right_menubar.margin_end = av_widget.get_recommended_margin_end ();
        }

        add (overlay);

        // Dynamic User CSS Hot-Reload (~/.config/wingpanel/wingpanel.css)
        try {
            var css_dir = Path.build_filename (Environment.get_user_config_dir (), "wingpanel");
            var user_css_file = File.new_for_path (Path.build_filename (css_dir, "wingpanel.css"));
            user_css_provider = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_screen (Gdk.Screen.get_default (), user_css_provider, Gtk.STYLE_PROVIDER_PRIORITY_USER);

            void reload_user_css () {
                try {
                    if (user_css_file.query_exists ()) {
                        user_css_provider.load_from_file (user_css_file);
                    } else {
                        user_css_provider.load_from_data ("");
                    }
                } catch (Error e) {
                    warning ("Error loading user wingpanel.css: %s", e.message);
                }
            }

            reload_user_css ();

            var schema_src = GLib.SettingsSchemaSource.get_default ();
            if (schema_src != null && schema_src.lookup ("org.gnome.desktop.interface", true) != null) {
                iface_settings = new GLib.Settings ("org.gnome.desktop.interface");
                iface_settings.changed["color-scheme"].connect (() => {
                    if (style_context.has_class ("maximized")) {
                        update_background (Services.BackgroundState.MAXIMIZED, 0);
                    }
                });
            }
            if (panel_settings.settings_schema.has_key ("panel-color-mode")) {
                panel_settings.changed["panel-color-mode"].connect (() => {
                    update_background (last_bg_state, 200);
                });
            }
            if (panel_settings.settings_schema.has_key ("panel-frosted")) {
                panel_settings.changed["panel-frosted"].connect (() => {
                    update_background (last_bg_state, 200);
                    get_avatar_widget ()?.redraw_avatar ();
                });
            }
            if (panel_settings.settings_schema.has_key ("panel-hide-mode")) {
                smart_hide_enabled = (panel_settings.get_string ("panel-hide-mode") == "smart");
                avatar_indicator.set_force_expanded (smart_hide_enabled);
                panel_settings.changed["panel-hide-mode"].connect (() => {
                    smart_hide_enabled = (panel_settings.get_string ("panel-hide-mode") == "smart");
                    avatar_indicator.set_force_expanded (smart_hide_enabled);
                    hide_state_changed ();
                });
            }

            var dir_file = File.new_for_path (css_dir);
            if (!dir_file.query_exists ()) {
                try {
                    dir_file.make_directory_with_parents ();
                } catch (Error e) {}
            }
            if (dir_file.query_exists ()) {
                user_css_monitor = dir_file.monitor_directory (FileMonitorFlags.NONE);
                user_css_monitor.changed.connect ((file, other, event) => {
                    if (file.get_basename () == "wingpanel.css") {
                        reload_user_css ();
                    }
                });
            }
        } catch (Error e) {
            warning ("User CSS monitor init error: %s", e.message);
        }

        unowned IndicatorManager indicator_manager = IndicatorManager.get_default ();
        indicator_manager.indicator_added.connect (add_indicator);
        indicator_manager.indicator_removed.connect (remove_indicator);

        indicator_manager.get_indicators ().@foreach ((indicator) => {
            add_indicator (indicator);

            return true;
        });

        style_context = get_style_context ();

        Services.BackgroundManager.get_default ().background_state_changed.connect (update_background);

        gesture_controller = new Gtk.GestureMultiPress (this);
        gesture_controller.pressed.connect ((n_press, x, y) => {
            begin_drag (x, y);
            gesture_controller.set_state (CLAIMED);
            gesture_controller.reset ();
        });

        scroll_controller = new Gtk.EventControllerScroll (this, BOTH_AXES);
        scroll_controller.scroll_end.connect (() => current_scroll_delta = 0);
        scroll_controller.scroll.connect ((dx, dy) => {
            if (!panel_settings.get_boolean ("scroll-to-switch-workspaces")) {
                return;
            }

            if (current_scroll_delta == 0) {
                Services.WMDBus.switch_workspace.begin (dx < 0 || dy < 0);
            }

            current_scroll_delta += dx + dy;

            if (current_scroll_delta.abs () > 1) { // Balance between reactive and ignoring misinput
                current_scroll_delta = 0;
            }
        });
    }

    private void begin_drag (double x, double y) {
        var window = get_window ();
        if (window == null) {
            return;
        }

        window.get_display ().get_default_seat ().ungrab ();

        popover_manager.close ();

        var background_manager = Services.BackgroundManager.get_default ();
        background_manager.begin_grab_focused_window ((int) x, (int) y);
    }

    public void cycle (bool forward) {
        var current = popover_manager.current_indicator;
        if (current == null) {
            return;
        }

        IndicatorEntry? sibling;
        if (forward) {
            sibling = get_next_sibling (current);
        } else {
            sibling = get_previous_sibling (current);
        }

        if (sibling != null) {
            popover_manager.current_indicator = sibling;
        }
    }

    private IndicatorEntry? get_next_sibling (IndicatorEntry current) {
        var left_children = left_menubar.get_children ();
        var center_children = center_menubar.get_children ();
        var right_children = right_menubar.get_children ();

        int index = left_children.index (current);
        if (index != -1) {
            if (index < left_children.length () - 1) {
                return left_children.nth_data (index + 1) as IndicatorEntry;
            } else if (center_children.length () > 0) {
                return center_children.first ().data as IndicatorEntry;
            } else if (right_children.length () > 0) {
                return right_children.first ().data as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        index = center_children.index (current);
        if (index != -1) {
            if (index < center_children.length () - 1) {
                return center_children.nth_data (index + 1) as IndicatorEntry;
            } else if (right_children.length () > 0) {
                return right_children.first ().data as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        index = right_children.index (current);
        if (index != -1) {
            if (index < right_children.length () - 1) {
                return right_children.nth_data (index + 1) as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        if (current == avatar_entry) {
            if (left_children.length () > 0) {
                return left_children.first ().data as IndicatorEntry;
            } else if (center_children.length () > 0) {
                return center_children.first ().data as IndicatorEntry;
            } else if (right_children.length () > 0) {
                return right_children.first ().data as IndicatorEntry;
            }
        }

        return null;
    }

    private IndicatorEntry? get_previous_sibling (IndicatorEntry current) {
        var left_children = left_menubar.get_children ();
        var center_children = center_menubar.get_children ();
        var right_children = right_menubar.get_children ();

        if (current == avatar_entry) {
            if (right_children.length () > 0) {
                return right_children.last ().data as IndicatorEntry;
            } else if (center_children.length () > 0) {
                return center_children.last ().data as IndicatorEntry;
            } else if (left_children.length () > 0) {
                return left_children.last ().data as IndicatorEntry;
            } else {
                return null;
            }
        }

        int index = right_children.index (current);
        if (index != -1) {
            if (index > 0) {
                return right_children.nth_data (index - 1) as IndicatorEntry;
            } else if (center_children.length () > 0) {
                return center_children.last ().data as IndicatorEntry;
            } else if (left_children.length () > 0) {
                return left_children.last ().data as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        index = center_children.index (current);
        if (index != -1) {
            if (index > 0) {
                return center_children.nth_data (index - 1) as IndicatorEntry;
            } else if (left_children.length () > 0) {
                return left_children.last ().data as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        index = left_children.index (current);
        if (index != -1) {
            if (index > 0) {
                return left_children.nth_data (index - 1) as IndicatorEntry;
            } else {
                return avatar_entry;
            }
        }

        return null;
    }

    public Widgets.AvatarWidget? get_avatar_widget () {
        return avatar_indicator.get_display_widget () as Widgets.AvatarWidget;
    }

    private void update_end_indicator_offset () {
        var av_widget = get_avatar_widget ();
        int offset = (av_widget != null) ? av_widget.get_recommended_content_offset () : 0;
        var children = right_menubar.get_children ();
        if (children != null && children.length () > 0) {
            unowned GLib.List<weak Gtk.Widget>? last_visible = null;
            for (unowned GLib.List<weak Gtk.Widget> l = children; l != null; l = l.next) {
                if (l.data.get_visible ()) {
                    last_visible = l;
                }
            }
            for (unowned GLib.List<weak Gtk.Widget> l = children; l != null; l = l.next) {
                var entry = l.data as IndicatorEntry;
                if (entry != null) {
                    entry.set_content_margin_end (l == last_visible ? offset : 0);
                }
            }
        }
    }

    public void update_monitor_dimensions (int width, int height) {
        monitor_w = width;
        monitor_h = height;
        place_datetime ();
    }

    private void place_datetime () {
        if (datetime_entry == null) {
            return;
        }

        double aspect_ratio = 16.0 / 9.0;
        int w = monitor_w;
        int h = monitor_h;

        if (w <= 0 || h <= 0) {
            var display = Gdk.Display.get_default ();
            if (display != null) {
                var monitor = display.get_primary_monitor ();
                if (monitor == null && display.get_n_monitors () > 0) {
                    monitor = display.get_monitor (0);
                }
                if (monitor != null) {
                    var geom = monitor.get_geometry ();
                    w = geom.width;
                    h = geom.height;
                }
            }
        }

        if (w > 0 && h > 0) {
            aspect_ratio = (double) w / (double) h;
        }

        bool is_wide = (aspect_ratio >= ASPECT_RATIO_WIDE_THRESHOLD);

        IndicatorBar target_bar = is_wide ? center_menubar : right_menubar;
        var current_parent = datetime_entry.get_parent () as Gtk.Container;

        if (current_parent != target_bar) {
            if (current_parent != null) {
                current_parent.remove (datetime_entry);
            }
            if (target_bar == center_menubar) {
                center_menubar.add (datetime_entry);
                datetime_entry.indicator_bar = center_menubar;
            } else {
                right_menubar.insert_sorted (datetime_entry);
            }
            datetime_entry.show_all ();
        }

        update_end_indicator_offset ();
    }

    private void add_indicator (Indicator indicator) {
        if (indicator.code_name != Indicator.DATETIME &&
            indicator.code_name != Indicator.QUICKSETTINGS &&
            indicator.code_name != Indicator.KEYBOARD) {
            return;
        }

        var indicator_entry = new IndicatorEntry (indicator, popover_manager);

        switch (indicator.code_name) {
            case Indicator.DATETIME:
                datetime_entry = indicator_entry;
                indicator_entry.set_transition_type (Gtk.RevealerTransitionType.SLIDE_DOWN);
                place_datetime ();
                break;
            default:
                indicator_entry.set_transition_type (Gtk.RevealerTransitionType.SLIDE_RIGHT);
                right_menubar.insert_sorted (indicator_entry);
                break;
        }

        indicator_entry.show_all ();
        update_end_indicator_offset ();
    }

    private void remove_indicator (Indicator indicator) {
        if (indicator.code_name == Indicator.DATETIME) {
            datetime_entry = null;
        }
        left_menubar.remove_indicator (indicator);
        center_menubar.remove_indicator (indicator);
        right_menubar.remove_indicator (indicator);
        update_end_indicator_offset ();
    }

    public void set_zones_revealed (bool left, bool right) {
        if (left_revealer != null) {
            left_revealer.reveal_child = left;
        }
        if (right_revealer != null) {
            right_revealer.reveal_child = right;
        }
        if (avatar_revealer != null) {
            avatar_revealer.reveal_child = right;
        }
    }

    public bool get_left_revealed () {
        return left_revealer == null || left_revealer.reveal_child;
    }

    public bool get_right_revealed () {
        return right_revealer == null || right_revealer.reveal_child;
    }

    public int get_left_width () {
        return int.max (120, left_menubar.get_allocated_width ());
    }

    public int get_right_width () {
        return int.max (180, right_group_box.get_allocated_width ());
    }

    public bool is_smart_hide_enabled () {
        return smart_hide_enabled;
    }

    public bool is_overlapping () {
        return current_overlapping;
    }

    private void update_background (Services.BackgroundState state, uint animation_duration) {
        if (style_provider == null) {
            style_provider = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_screen (
                Gdk.Screen.get_default (),
                style_provider,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
        }

        string css = """
            panel {
                transition: all %ums cubic-bezier(0.4, 0, 0.2, 1);
            }
        """.printf (animation_duration);

        try {
            style_provider.load_from_data (css, css.length);
        } catch (Error e) {
            warning ("Parsing own style configuration failed: %s", e.message);
        }

        last_bg_state = state;
        bool next_overlap = (state == Services.BackgroundState.MAXIMIZED) || Services.BackgroundManager.get_default ().get_is_compact ();
        if (next_overlap != current_overlapping) {
            current_overlapping = next_overlap;
            hide_state_changed ();
        }
        switch (state) {
            case Services.BackgroundState.DARK :
                last_was_color_light = true;
                style_context.add_class ("color-light");
                style_context.remove_class ("color-dark");
                style_context.remove_class ("maximized");
                style_context.remove_class ("translucent");
                break;
            case Services.BackgroundState.LIGHT:
                last_was_color_light = false;
                style_context.add_class ("color-dark");
                style_context.remove_class ("color-light");
                style_context.remove_class ("maximized");
                style_context.remove_class ("translucent");
                break;
            case Services.BackgroundState.MAXIMIZED:
                style_context.add_class ("maximized");
                bool is_dark = (iface_settings != null && iface_settings.get_string ("color-scheme") == "prefer-dark");
                if (!is_dark) {
                    style_context.add_class ("color-light");
                    style_context.remove_class ("color-dark");
                } else {
                    style_context.add_class ("color-dark");
                    style_context.remove_class ("color-light");
                }
                style_context.remove_class ("translucent");
                break;
            case Services.BackgroundState.TRANSLUCENT_DARK:
                last_was_color_light = true;
                style_context.add_class ("translucent");
                style_context.add_class ("color-light");
                style_context.remove_class ("color-dark");
                style_context.remove_class ("maximized");
                break;
            case Services.BackgroundState.TRANSLUCENT_LIGHT:
                last_was_color_light = false;
                style_context.add_class ("translucent");
                style_context.add_class ("color-dark");
                style_context.remove_class ("color-light");
                style_context.remove_class ("maximized");
                break;
        }
        string panel_color_mode = (panel_settings != null && panel_settings.settings_schema.has_key ("panel-color-mode"))
            ? panel_settings.get_string ("panel-color-mode")
            : "auto";
        if (panel_color_mode == "light") {
            last_was_color_light = true;
            style_context.add_class ("color-light");
            style_context.remove_class ("color-dark");
        } else if (panel_color_mode == "dark") {
            last_was_color_light = false;
            style_context.add_class ("color-dark");
            style_context.add_class ("translucent");
            style_context.remove_class ("color-light");
        } else if (panel_color_mode == "transparent") {
            last_was_color_light = false;
            style_context.add_class ("color-dark");
            style_context.remove_class ("color-light");
            style_context.remove_class ("translucent");
            style_context.remove_class ("maximized");
        }

        bool panel_frosted = (panel_settings != null && panel_settings.settings_schema.has_key ("panel-frosted"))
            ? panel_settings.get_boolean ("panel-frosted")
            : true;
        if (!panel_frosted && panel_color_mode != "transparent") {
            style_context.add_class ("no-frost");
        } else {
            style_context.remove_class ("no-frost");
        }
        get_avatar_widget ()?.redraw_avatar ();
    }
}
