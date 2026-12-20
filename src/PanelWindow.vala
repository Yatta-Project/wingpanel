/*
 * Copyright (c) 2011-2015 Wingpanel Developers (http://launchpad.net/wingpanel)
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

public class Wingpanel.PanelWindow : Gtk.Window {
    public Services.PopoverManager popover_manager;

    private Widgets.Panel panel;
    private Gtk.EventControllerKey key_controller; // For keeping in memory
    private Gtk.GestureMultiPress avatar_gesture;
    private Gtk.Revealer revealer;
    private int monitor_width;
    private int monitor_height;
    private int panel_height;
    private bool expanded = false;
    private bool last_dim_expanded = false;
    private bool is_compact = false;
    private bool is_panel_overlapping = false;
    private bool left_hovered = false;
    private bool right_hovered = false;
    private uint hide_timer_id = 0;
    private uint show_timer_id = 0;
    private bool pending_left_show = false;
    private bool pending_right_show = false;
    private const int HOVER_TRIGGER_HEIGHT = 2;
    private const uint HIDE_DELAY_MS = 280;
    private const uint SHOW_DELAY_MS = 80;

    private Pantheon.Desktop.Shell? desktop_shell;
    private Pantheon.Desktop.Panel? desktop_panel;

    public PanelWindow (Gtk.Application application) {
        Object (
            application: application,
            app_paintable: true,
            decorated: false,
            resizable: false,
            skip_pager_hint: true,
            skip_taskbar_hint: true,
            vexpand: false
        );

        var app_provider = new Gtk.CssProvider ();
        app_provider.load_from_resource ("io/elementary/wingpanel/Application.css");
        Gtk.StyleContext.add_provider_for_screen (Gdk.Screen.get_default (), app_provider, Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);

        this.screen.size_changed.connect (update_panel_dimensions);
        this.screen.monitors_changed.connect (update_panel_dimensions);
        this.screen_changed.connect (update_visual);

        update_visual ();

        popover_manager = new Services.PopoverManager (this);

        panel = new Widgets.Panel (popover_manager);
        panel.realize.connect (on_realize);

        var cycle_action = new SimpleAction ("cycle", null);
        cycle_action.activate.connect (() => panel.cycle (true));

        var cycle_back_action = new SimpleAction ("cycle-back", null);
        cycle_back_action.activate.connect (() => panel.cycle (false));

        application.add_action (cycle_action);
        application.add_action (cycle_back_action);
        application.set_accels_for_action ("app.cycle", {"<Control>Tab"});
        application.set_accels_for_action ("app.cycle-back", {"<Control><Shift>Tab"});

        revealer = new Gtk.Revealer () {
            child = panel,
            reveal_child = true,
            transition_type = NONE
        };

        child = revealer;

        key_controller = new Gtk.EventControllerKey (this);
        key_controller.key_pressed.connect (on_key_pressed);

        panel.size_allocate.connect (update_panel_dimensions);

        notify["scale-factor"].connect (on_scale_changed);

        this.size_allocate.connect_after ((allocation) => {
            if (popover_manager != null && popover_manager.current_indicator != null) {
                popover_manager.clamp_popover ();
            }
        });

        Services.BackgroundManager.get_default ().compact_changed.connect ((compact) => {
            is_compact = compact;
            popover_manager.update_pointing_rect ();
            apply_zone_visibility ();
        });

        Services.BackgroundManager.get_default ().panel_overlap_changed.connect ((overlapping) => {
            is_panel_overlapping = overlapping;
            on_hide_state_changed ();
        });

        popover_manager.notify["current-indicator"].connect (() => {
            is_compact = Services.BackgroundManager.get_default ().get_is_compact ();
            apply_zone_visibility ();
            this.queue_draw ();
        });

        panel.hide_state_changed.connect (on_hide_state_changed);

        add_events (Gdk.EventMask.ENTER_NOTIFY_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK | Gdk.EventMask.POINTER_MOTION_MASK);
        enter_notify_event.connect ((e) => {
            update_hover_from_device (e.get_device (), e.x, e.y);
            return false;
        });
        motion_notify_event.connect ((e) => {
            update_hover_from_device (e.get_device (), e.x, e.y);
            return false;
        });
        leave_notify_event.connect ((e) => {
            if (e.detail == Gdk.NotifyType.INFERIOR) {
                return false;
            }
            cancel_pending_show ();
            if (should_auto_hide ()) {
                schedule_hide ();
            }
            return false;
        });

        avatar_gesture = new Gtk.GestureMultiPress (this) {
            propagation_phase = Gtk.PropagationPhase.CAPTURE
        };
        avatar_gesture.pressed.connect ((n_press, x, y) => {
            if (popover_manager.current_indicator != null &&
                popover_manager.current_indicator != panel.avatar_entry) {
                var avatar = panel.get_avatar_widget ();
                if (avatar != null && avatar.get_visible ()) {
                    int w = avatar.get_allocated_width ();
                    if (w <= 0) {
                        w = avatar.get_current_width ();
                    }
                    double rel_x = x - (monitor_width - w);
                    double rel_y = y;
                    if (rel_x >= 0 && avatar.is_point_inside (rel_x, rel_y)) {
                        popover_manager.current_indicator = panel.avatar_entry;
                        avatar_gesture.set_state (Gtk.EventSequenceState.CLAIMED);
                    }
                }
            }
        });
    }

    private void on_realize () {
        update_panel_dimensions ();
        Services.BackgroundManager.initialize (STRUT_BAR_HEIGHT);

        if (Gdk.Display.get_default () is Gdk.Wayland.Display) {
            // We have to wrap in Idle otherwise the Meta.Window of the WaylandSurface in Gala is still null
            Idle.add_once (init_wl);
        } else {
            init_x ();
        }
    }

    private void update_panel_dimensions () {
        panel_height = panel.get_allocated_height ();

        // We just use our monitor because Gala makes sure we are always on the primary one
        var monitor_dimensions = get_display ().get_monitor_at_window (get_window ()).get_geometry ();

        if (!Services.DisplayConfig.is_logical_layout () && Gdk.Display.get_default () is Gdk.Wayland.Display) {
            monitor_dimensions.width /= get_scale_factor ();
            monitor_dimensions.height /= get_scale_factor ();
            monitor_dimensions.x /= get_scale_factor ();
            monitor_dimensions.y /= get_scale_factor ();
        }

        if (monitor_dimensions.width == monitor_width && monitor_dimensions.height == monitor_height && last_dim_expanded == this.expanded) {
            return;
        }
        last_dim_expanded = this.expanded;
        monitor_width = monitor_dimensions.width;
        monitor_height = monitor_dimensions.height;

        panel.update_monitor_dimensions (monitor_width, monitor_height);

        this.set_size_request (monitor_width, (this.expanded ? monitor_height : -1));
        update_input_region ();
    }

    private void update_visual () {
        var visual = this.screen.get_rgba_visual ();

        if (visual == null) {
            warning ("Compositing not available, things will Look Bad (TM)");
        } else {
            this.set_visual (visual);
        }
    }

    private bool on_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (keyval == Gdk.Key.Escape) {
            popover_manager.close ();
        }

        return Gdk.EVENT_PROPAGATE;
    }

    public void set_expanded (bool expand) {
        if (expand) {
            if (!this.expanded) {
                Services.BackgroundManager.get_default ().remember_window ();
                this.expanded = true;
            }
            this.set_size_request (monitor_width, monitor_height);

            if (desktop_panel != null) {
                desktop_panel.focus ();
            }
            update_input_region ();
        } else {
            if (this.expanded) {
                Services.BackgroundManager.get_default ().restore_window ();
                this.expanded = false;
            }
            this.set_size_request (monitor_width, -1);
            this.resize (monitor_width, 1);
            update_input_region ();
        }
    }

    public void toggle_indicator (string name) {
        popover_manager.toggle_popover_visible (name);

        if (desktop_panel != null) {
            desktop_panel.focus ();
        }
    }

    private void on_scale_changed () {
        if (desktop_panel != null) {
            desktop_panel.set_size (-1, get_effective_strut_height ());
        } else {
            init_x ();
        }

        update_panel_dimensions ();
    }

    private bool should_auto_hide () {
        return panel != null && panel.is_smart_hide_enabled () && is_panel_overlapping;
    }

    private void on_hide_state_changed () {
        if (desktop_panel != null) {
            desktop_panel.set_size (-1, get_effective_strut_height ());
        }
        if (!should_auto_hide ()) {
            cancel_pending_show ();
            if (hide_timer_id != 0) {
                Source.remove (hide_timer_id);
                hide_timer_id = 0;
            }
            left_hovered = true;
            right_hovered = true;
        } else {
            left_hovered = false;
            right_hovered = false;
        }
        apply_zone_visibility ();
    }

    private void update_hover_from_device (Gdk.Device? device, double fallback_x, double fallback_y) {
        double x = fallback_x;
        double y = fallback_y;
        unowned var win = get_window ();
        if (win != null && device != null) {
            int px, py;
            win.get_device_position (device, out px, out py, null);
            x = px;
            y = py;
        }
        update_hover_from_coords (x, y);
    }

    private void cancel_pending_show () {
        if (show_timer_id != 0) {
            Source.remove (show_timer_id);
            show_timer_id = 0;
        }
        pending_left_show = false;
        pending_right_show = false;
    }

    private void update_hover_from_coords (double x, double y) {
        if (!should_auto_hide ()) {
            cancel_pending_show ();
            left_hovered = true;
            right_hovered = true;
            apply_zone_visibility ();
            return;
        }
        int lw = panel.get_left_width ();
        int rw = panel.get_right_width ();
        int right_start = monitor_width - rw;
        bool hit = false;
        if (y <= HOVER_TRIGGER_HEIGHT + 2) {
            if (x <= lw) {
                if (!panel.get_left_revealed () && !panel.get_right_revealed ()) {
                    pending_left_show = true;
                    pending_right_show = false;
                    if (show_timer_id == 0) {
                        show_timer_id = Timeout.add (SHOW_DELAY_MS, () => {
                            show_timer_id = 0;
                            left_hovered = pending_left_show;
                            right_hovered = pending_right_show;
                            apply_zone_visibility ();
                            return false;
                        });
                    }
                    return;
                }
                cancel_pending_show ();
                left_hovered = true;
                right_hovered = false;
                hit = true;
            } else if (x >= right_start) {
                if (!panel.get_left_revealed () && !panel.get_right_revealed ()) {
                    pending_left_show = false;
                    pending_right_show = true;
                    if (show_timer_id == 0) {
                        show_timer_id = Timeout.add (SHOW_DELAY_MS, () => {
                            show_timer_id = 0;
                            left_hovered = pending_left_show;
                            right_hovered = pending_right_show;
                            apply_zone_visibility ();
                            return false;
                        });
                    }
                    return;
                }
                cancel_pending_show ();
                right_hovered = true;
                left_hovered = false;
                hit = true;
            }
        } else {
            cancel_pending_show ();
            if (panel.get_left_revealed () && x <= lw) {
                left_hovered = true;
                hit = true;
            }
            if (panel.get_right_revealed () && x >= right_start) {
                right_hovered = true;
                hit = true;
            }
        }
        if (hit && hide_timer_id != 0) {
            Source.remove (hide_timer_id);
            hide_timer_id = 0;
        }
        apply_zone_visibility ();
    }

    private void schedule_hide () {
        if (hide_timer_id != 0) {
            Source.remove (hide_timer_id);
        }
        hide_timer_id = Timeout.add (HIDE_DELAY_MS, () => {
            hide_timer_id = 0;
            if (popover_manager.current_indicator != null || this.expanded) {
                return false;
            }
            left_hovered = false;
            right_hovered = false;
            apply_zone_visibility ();
            return false;
        });
    }

    private void apply_zone_visibility () {
        if (panel == null) {
            return;
        }
        if (!should_auto_hide ()) {
            panel.set_zones_revealed (true, true);
        } else if (popover_manager.current_indicator != null || this.expanded) {
            panel.set_zones_revealed (left_hovered, right_hovered || !left_hovered);
        } else {
            panel.set_zones_revealed (left_hovered, right_hovered);
        }
        update_input_region ();
    }

    private void update_input_region () {
        unowned var win = get_window ();
        if (win == null) {
            return;
        }

        if (this.expanded || popover_manager.current_indicator != null) {
            win.input_shape_combine_region (null, 0, 0);
            return;
        }

        if (should_auto_hide ()) {
            int lw = panel.get_left_width ();
            int rw = panel.get_right_width ();
            int right_start = int.max (lw, monitor_width - rw);
            var region = new Cairo.Region ();
            region.union_rectangle (Cairo.RectangleInt () {
                x = 0,
                y = 0,
                width = lw,
                height = panel.get_left_revealed () ? STRUT_BAR_HEIGHT : HOVER_TRIGGER_HEIGHT
            });
            region.union_rectangle (Cairo.RectangleInt () {
                x = right_start,
                y = 0,
                width = monitor_width - right_start,
                height = panel.get_right_revealed () ? STRUT_BAR_HEIGHT : HOVER_TRIGGER_HEIGHT
            });
            if (panel.get_right_revealed () && (!is_compact || panel.is_smart_hide_enabled ())) {
                var avatar = panel.get_avatar_widget ();
                int w = (avatar != null) ? avatar.get_current_width () : 61;
                int h = (avatar != null) ? avatar.get_current_height () : 57;
                if (w < 61) w = 61;
                if (h < 57) h = 57;
                int click_h = int.min (h, 58);
                region.union_rectangle (Cairo.RectangleInt () {
                    x = monitor_width - w,
                    y = STRUT_BAR_HEIGHT,
                    width = w,
                    height = click_h - STRUT_BAR_HEIGHT
                });
            }
            win.input_shape_combine_region (region, 0, 0);
            return;
        }

        var bar_rect = Cairo.RectangleInt () {
            x = 0,
            y = 0,
            width = monitor_width,
            height = STRUT_BAR_HEIGHT
        };
        var region = new Cairo.Region.rectangle (bar_rect);

        if (!is_compact || panel.is_smart_hide_enabled ()) {
            var avatar = panel.get_avatar_widget ();
            int w = (avatar != null) ? avatar.get_current_width () : 61;
            int h = (avatar != null) ? avatar.get_current_height () : 57;
            if (w < 61) w = 61;
            if (h < 57) h = 57;
            int click_h = int.min (h, 58);
            var avatar_rect = Cairo.RectangleInt () {
                x = monitor_width - w,
                y = STRUT_BAR_HEIGHT,
                width = w,
                height = click_h - STRUT_BAR_HEIGHT
            };
            region.union_rectangle (avatar_rect);
        }

        win.input_shape_combine_region (region, 0, 0);
    }

    public Widgets.AvatarWidget? get_avatar_widget () {
        return panel != null ? panel.get_avatar_widget () : null;
    }

    public int get_monitor_width () {
        return monitor_width;
    }

    private const int STRUT_BAR_HEIGHT = 36;

    private int get_effective_strut_height () {
        if (panel != null && panel.is_smart_hide_enabled ()) {
            return 0;
        }
        return get_strut_height ();
    }

    private int get_strut_height () {
        if (!Services.DisplayConfig.is_logical_layout ()) {
            return STRUT_BAR_HEIGHT * get_scale_factor ();
        }

        return STRUT_BAR_HEIGHT;
    }

    private int get_actual_height () {
        if (!Services.DisplayConfig.is_logical_layout ()) {
            return get_allocated_height () * get_scale_factor ();
        }

        return get_allocated_height ();
    }

    private void init_x () {
        var display = Gdk.Display.get_default ();
        if (display is Gdk.X11.Display) {
            unowned var xdisplay = ((Gdk.X11.Display) display).get_xdisplay ();

            var window = ((Gdk.X11.Window) get_window ()).get_xid ();

            var prop = xdisplay.intern_atom ("_MUTTER_HINTS", false);

            var value = "anchor=4:hide-mode=0:size=-1,%d".printf (get_effective_strut_height ());

            xdisplay.change_property (window, prop, X.XA_STRING, 8, 0, (uchar[]) value, value.length);
        }
    }

    public void registry_handle_global (Wl.Registry wl_registry, uint32 name, string @interface, uint32 version) {
        if (@interface == "io_elementary_pantheon_shell_v1") {
            desktop_shell = wl_registry.bind<Pantheon.Desktop.Shell> (name, ref Pantheon.Desktop.Shell.iface, uint32.min (version, 1));
            unowned var window = get_window ();
            if (window is Gdk.Wayland.Window) {
                unowned var wl_surface = ((Gdk.Wayland.Window) window).get_wl_surface ();
                desktop_panel = desktop_shell.get_panel (wl_surface);
                desktop_panel.set_anchor (TOP);
                desktop_panel.set_hide_mode (NEVER);
                desktop_panel.set_size (-1, get_effective_strut_height ());

                Idle.add_once (update_panel_dimensions); // Update again since we now can be 100% sure that we are on the primary monitor
            }
        }
    }

    private static Wl.RegistryListener registry_listener;
    private void init_wl () {
        registry_listener.global = registry_handle_global;
        unowned var display = Gdk.Display.get_default ();
        if (display is Gdk.Wayland.Display) {
            unowned var wl_display = ((Gdk.Wayland.Display) display).get_wl_display ();
            var wl_registry = wl_display.get_registry ();
            wl_registry.add_listener (
                registry_listener,
                this
            );

            if (wl_display.roundtrip () < 0) {
                return;
            }
        }
    }
}
