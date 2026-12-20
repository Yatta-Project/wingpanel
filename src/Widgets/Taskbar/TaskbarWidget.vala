/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * TaskbarWidget: Taskbar container in Wingpanel left bar with workspace grouping and drag-drop support
 */

namespace Wingpanel.Widgets {

public class TaskbarSeparator : Gtk.EventBox {
    public int workspace_index { get; set; default = 0; }
    public int target_existing_workspace { get; set; default = -1; }
    public bool is_pinned_separator { get; construct set; default = false; }
    public bool is_active { get; private set; default = false; }
    private Gtk.Box inner_line;

    private uint shake_timeout_id = 0;
    private int shake_step = 0;
    private int orig_margin_start = 0;
    private int orig_margin_end = 0;

    public TaskbarSeparator (int ws_index, bool is_pinned = false) {
        Object (workspace_index: ws_index, is_pinned_separator: is_pinned);
    }

    construct {
        valign = Gtk.Align.CENTER;
        set_size_request (4, 28);
        add_events (Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.ENTER_NOTIFY_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK);

        inner_line = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER
        };
        inner_line.get_style_context ().add_class ("taskbar-separator-line");

        var ctx = get_style_context ();
        ctx.add_class ("taskbar-separator");
        update_tooltip ();

        add (inner_line);
        inner_line.show ();
    }

    public void shake () {
        if (shake_timeout_id != 0) {
            return;
        }
        orig_margin_start = inner_line.margin_start;
        orig_margin_end = inner_line.margin_end;
        shake_step = 0;

        int[] offsets = { -4, 4, -4, 4, -3, 3, -2, 2, -1, 1, 0 };

        shake_timeout_id = GLib.Timeout.add (22, () => {
            if (shake_step >= offsets.length) {
                inner_line.margin_start = orig_margin_start;
                inner_line.margin_end = orig_margin_end;
                shake_timeout_id = 0;
                return GLib.Source.REMOVE;
            }

            int dx = offsets[shake_step];
            inner_line.margin_start = orig_margin_start + dx;
            inner_line.margin_end = orig_margin_end - dx;
            shake_step++;
            return GLib.Source.CONTINUE;
        });
    }

    public void set_active (bool active) {
        if (this.is_active == active) {
            update_tooltip ();
            return;
        }
        this.is_active = active;
        var ctx = get_style_context ();
        if (active) {
            ctx.add_class ("active");
        } else {
            ctx.remove_class ("active");
        }
        update_tooltip ();
    }

    public void update_tooltip () {
        if (is_active) {
            int display_idx = (target_existing_workspace >= 0) ? target_existing_workspace + 1 : workspace_index + 1;
            set_tooltip_text (_("Текущий рабочий стол %d").printf (display_idx));
        } else if (target_existing_workspace >= 0) {
            set_tooltip_text (_("Рабочий стол %d").printf (target_existing_workspace + 1));
        } else {
            if (is_pinned_separator || workspace_index == 0) {
                set_tooltip_text (_("Вставить рабочий стол перед всеми"));
            } else {
                set_tooltip_text (_("Вставить рабочий стол здесь"));
            }
        }
    }

    public override bool enter_notify_event (Gdk.EventCrossing event) {
        set_state_flags (Gtk.StateFlags.PRELIGHT, false);
        get_style_context ().add_class ("hover");
        if (get_window () != null) {
            get_window ().set_cursor (new Gdk.Cursor.from_name (get_display (), "pointer"));
        }
        return base.enter_notify_event (event);
    }

    public override bool leave_notify_event (Gdk.EventCrossing event) {
        unset_state_flags (Gtk.StateFlags.PRELIGHT);
        get_style_context ().remove_class ("hover");
        if (get_window () != null) {
            get_window ().set_cursor (null);
        }
        return base.leave_notify_event (event);
    }

    public override bool button_press_event (Gdk.EventButton event) {
        if (event.button == Gdk.BUTTON_PRIMARY) {
            if (is_active) {
                shake ();
                return true;
            }
            insert_workspace ();
            return true;
        }
        return base.button_press_event (event);
    }

    public void insert_workspace () {
        var gala = GalaIntegration.get_default ();
        if (target_existing_workspace >= 0) {
            gala.activate_workspace (target_existing_workspace);
        } else {
            gala.activate_or_insert_workspace_at.begin (workspace_index);
        }
    }

    public void set_drag_hover (bool hover) {
        var ctx = get_style_context ();
        if (hover) {
            ctx.add_class ("drag-hover");
        } else {
            ctx.remove_class ("drag-hover");
        }
    }
}

public class TaskbarEmptyWorkspaceSlot : Gtk.Button {
    public int workspace_index { get; construct set; default = 0; }
    private Gtk.Box dot;

    public TaskbarEmptyWorkspaceSlot (int ws_index) {
        Object (workspace_index: ws_index);
    }

    construct {
        relief = Gtk.ReliefStyle.NONE;
        can_focus = false;
        valign = Gtk.Align.CENTER;
        add_events (Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);

        var ctx = get_style_context ();
        ctx.add_class ("flat");
        ctx.add_class ("taskbar-workspace-empty");

        set_tooltip_text (_("Рабочий стол %d").printf (workspace_index + 1));

        dot = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER
        };
        dot.get_style_context ().add_class ("empty-dot");
        add (dot);
        dot.show ();

        clicked.connect (() => {
            GalaIntegration.get_default ().activate_workspace (workspace_index);
        });
    }

    public override bool scroll_event (Gdk.EventScroll event) {
        var gala = GalaIntegration.get_default ();
        int cur = gala.active_workspace_index;
        if (event.direction == Gdk.ScrollDirection.UP || (event.direction == Gdk.ScrollDirection.SMOOTH && event.delta_y < 0)) {
            if (cur > 0) {
                gala.activate_workspace (cur - 1);
            }
            return true;
        } else if (event.direction == Gdk.ScrollDirection.DOWN || (event.direction == Gdk.ScrollDirection.SMOOTH && event.delta_y > 0)) {
            if (cur < gala.n_workspaces - 1) {
                gala.activate_workspace (cur + 1);
            }
            return true;
        }
        return false;
    }

    public void set_active (bool active) {
        var ctx = dot.get_style_context ();
        if (active) {
            ctx.add_class ("active");
        } else {
            ctx.remove_class ("active");
        }
    }

    public void set_drag_hover (bool hover) {
        var ctx = get_style_context ();
        if (hover) {
            ctx.add_class ("drag-hover");
        } else {
            ctx.remove_class ("drag-hover");
        }
    }
}

public class TaskbarNewWorkspaceTarget : Gtk.Button {
    private Gtk.Image plus_icon;
    public bool is_active { get; private set; default = false; }
    public int target_existing_workspace { get; set; default = -1; }

    private uint shake_timeout_id = 0;
    private int shake_step = 0;
    private int orig_margin_start = 0;
    private int orig_margin_end = 0;

    public TaskbarNewWorkspaceTarget () {
        relief = Gtk.ReliefStyle.NONE;
        can_focus = false;
        valign = Gtk.Align.CENTER;
        set_size_request (14, 28);
        add_events (Gdk.EventMask.BUTTON_PRESS_MASK | Gdk.EventMask.ENTER_NOTIFY_MASK | Gdk.EventMask.LEAVE_NOTIFY_MASK);

        var ctx = get_style_context ();
        ctx.add_class ("flat");
        ctx.add_class ("taskbar-new-workspace-target");

        update_tooltip ();

        plus_icon = new Gtk.Image.from_icon_name ("list-add-symbolic", Gtk.IconSize.MENU) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER
        };

        add (plus_icon);
        plus_icon.show ();

        clicked.connect (() => {
            if (is_active) {
                shake ();
                return;
            }
            create_workspace_at_end ();
        });
    }

    public void shake () {
        if (shake_timeout_id != 0) {
            return;
        }
        orig_margin_start = plus_icon.margin_start;
        orig_margin_end = plus_icon.margin_end;
        shake_step = 0;

        int[] offsets = { -4, 4, -4, 4, -3, 3, -2, 2, -1, 1, 0 };

        shake_timeout_id = GLib.Timeout.add (22, () => {
            if (shake_step >= offsets.length) {
                plus_icon.margin_start = orig_margin_start;
                plus_icon.margin_end = orig_margin_end;
                shake_timeout_id = 0;
                return GLib.Source.REMOVE;
            }

            int dx = offsets[shake_step];
            plus_icon.margin_start = orig_margin_start + dx;
            plus_icon.margin_end = orig_margin_end - dx;
            shake_step++;
            return GLib.Source.CONTINUE;
        });
    }

    public void set_active (bool active) {
        if (this.is_active == active) {
            update_tooltip ();
            return;
        }
        this.is_active = active;
        var ctx = get_style_context ();
        if (active) {
            ctx.add_class ("active");
        } else {
            ctx.remove_class ("active");
        }
        update_tooltip ();
    }

    public void update_tooltip () {
        if (is_active) {
            int display_idx = (target_existing_workspace >= 0) ? target_existing_workspace + 1 : GalaIntegration.get_default ().n_workspaces;
            set_tooltip_text (_("Текущий рабочий стол %d").printf (display_idx));
        } else if (target_existing_workspace >= 0) {
            set_tooltip_text (_("Рабочий стол %d").printf (target_existing_workspace + 1));
        } else {
            set_tooltip_text (_("Создать рабочий стол"));
        }
    }

    public override bool enter_notify_event (Gdk.EventCrossing event) {
        set_state_flags (Gtk.StateFlags.PRELIGHT, false);
        get_style_context ().add_class ("hover");
        if (get_window () != null) {
            get_window ().set_cursor (new Gdk.Cursor.from_name (get_display (), "pointer"));
        }
        return base.enter_notify_event (event);
    }

    public override bool leave_notify_event (Gdk.EventCrossing event) {
        unset_state_flags (Gtk.StateFlags.PRELIGHT);
        get_style_context ().remove_class ("hover");
        if (get_window () != null) {
            get_window ().set_cursor (null);
        }
        return base.leave_notify_event (event);
    }

    public void create_workspace_at_end () {
        var gala = GalaIntegration.get_default ();
        if (target_existing_workspace >= 0) {
            gala.activate_workspace (target_existing_workspace);
        } else {
            int last_ws = gala.n_workspaces - 1;
            if (last_ws >= 0 && gala.count_windows_on_workspace (last_ws) == 0) {
                gala.activate_workspace (last_ws);
            } else {
                gala.activate_or_insert_workspace_at.begin (gala.n_workspaces);
            }
        }
    }

    public void set_drag_active (bool active) {
        var ctx = get_style_context ();
        if (active) {
            ctx.add_class ("drag-active");
        } else {
            ctx.remove_class ("drag-active");
            ctx.remove_class ("drag-hover");
        }
    }

    public void set_drag_hover (bool hover) {
        var ctx = get_style_context ();
        if (hover) {
            ctx.add_class ("drag-hover");
        } else {
            ctx.remove_class ("drag-hover");
        }
    }
}

public class TaskbarWidget : Gtk.Box {
    private static unowned TaskbarWidget? instance = null;
    private GLib.Settings dock_settings;
    private GLib.Settings panel_settings;
    private GalaIntegration gala;
    private Gee.HashMap<string, Gtk.Widget> all_widgets;
    private Gee.ArrayList<string> current_order;

    private TaskbarItem? active_drag_item = null;
    private Gtk.Widget? current_hover_target = null;
    private bool drag_pending_refresh = false;
    private uint drag_watchdog_id = 0;

    private double scroll_accum_y = 0;
    private int64 last_scroll_time_ms = 0;
    private bool initial_sync_done = false;

    internal class AnimatedSlot : Gtk.Bin {
        public double progress { get; private set; default = 1.0; }
        public bool is_collapsing { get; private set; default = false; }
        private double start_p = 1.0;
        private double target_p = 1.0;
        private int64 anim_start_us = 0;
        private const int64 DURATION_US = 220000;
        private uint tick_id = 0;
        public signal void collapsed ();

        public AnimatedSlot (TaskbarItem child, bool animate) {
            set_has_window (false);
            valign = Gtk.Align.CENTER;
            hexpand = false;
            vexpand = false;
            progress = animate ? 0.0 : 1.0;
            start_p = progress;
            target_p = 1.0;
            add (child);
            show_all ();
            if (animate) {
                GLib.Idle.add (() => {
                    if (get_parent () != null) {
                        animate_to (1.0);
                    }
                    return GLib.Source.REMOVE;
                });
            }
        }

        ~AnimatedSlot () {
            if (tick_id != 0) {
                remove_tick_callback (tick_id);
                tick_id = 0;
            }
        }

        public void collapse () {
            is_collapsing = true;
            animate_to (0.0);
        }

        private void animate_to (double target) {
            start_p = progress;
            target_p = target;
            anim_start_us = 0;
            if (tick_id == 0) {
                tick_id = add_tick_callback (on_tick);
            }
        }

        private bool on_tick (Gtk.Widget w, Gdk.FrameClock clock) {
            int64 now = clock.get_frame_time ();
            if (anim_start_us == 0) {
                anim_start_us = now;
            }
            double t = (double) (now - anim_start_us) / (double) DURATION_US;
            if (t >= 1.0) {
                progress = target_p;
                tick_id = 0;
                queue_resize ();
                if (target_p <= 0.001) {
                    collapsed ();
                }
                return Source.REMOVE;
            }
            double inv = 1.0 - t;
            double ease = 1.0 - inv * inv * inv;
            progress = start_p + (target_p - start_p) * ease;
            queue_resize ();
            return Source.CONTINUE;
        }

        public override void get_preferred_width (out int min_w, out int nat_w) {
            unowned var child = get_child ();
            if (child != null && child.get_visible ()) {
                int c_min = 0, c_nat = 0;
                child.get_preferred_width (out c_min, out c_nat);
                int cur = (int) Math.round (c_nat * progress);
                min_w = cur;
                nat_w = cur;
            } else {
                min_w = 0;
                nat_w = 0;
            }
        }

        public override void size_allocate (Gtk.Allocation allocation) {
            set_allocation (allocation);
            unowned var child = get_child ();
            if (child != null && child.get_visible ()) {
                int c_min = 0, c_nat = 0;
                child.get_preferred_width (out c_min, out c_nat);
                Gtk.Allocation child_alloc = {
                    allocation.x,
                    allocation.y,
                    int.max (allocation.width, c_min),
                    allocation.height
                };
                child.size_allocate (child_alloc);
            }
        }

        public override bool draw (Cairo.Context cr) {
            if (progress <= 0.01) {
                return true;
            }
            unowned var child = get_child ();
            if (child == null || !child.get_visible ()) {
                return true;
            }
            Gtk.Allocation alloc;
            get_allocation (out alloc);
            int c_min = 0, c_nat = 0;
            child.get_preferred_width (out c_min, out c_nat);
            int child_w = int.max (alloc.width, c_min);

            cr.save ();
            if (alloc.width < child_w && child_w > 0) {
                double sx = (double) alloc.width / (double) child_w;
                cr.scale (sx, 1.0);
            }
            if (progress < 0.99) {
                cr.push_group ();
                base.draw (cr);
                cr.pop_group_to_source ();
                cr.paint_with_alpha (progress);
            } else {
                base.draw (cr);
            }
            cr.restore ();
            return true;
        }
    }

    private static TaskbarItem? unwrap_taskbar_item (Gtk.Widget? w) {
        if (w is TaskbarItem) return (TaskbarItem) w;
        if (w is AnimatedSlot) return ((AnimatedSlot) w).get_child () as TaskbarItem;
        return null;
    }

    private static AnimatedSlot wrap_in_revealer (TaskbarItem item, bool animate) {
        return new AnimatedSlot (item, animate);
    }

    public static unowned TaskbarWidget? get_default () {
        return instance;
    }

    class construct {
        set_css_name ("taskbar");
    }

    public TaskbarWidget () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 4);
        instance = this;
    }

    construct {
        valign = Gtk.Align.CENTER;
        all_widgets = new Gee.HashMap<string, Gtk.Widget> ();
        current_order = new Gee.ArrayList<string> ();

        dock_settings = new GLib.Settings ("io.elementary.dock");
        dock_settings.changed["launchers"].connect (() => {
            GLib.Idle.add (() => {
                refresh_items ();
                return GLib.Source.REMOVE;
            });
        });

        panel_settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
        panel_settings.changed["indicator-color-mode"].connect (() => {
            update_indicator_colors ();
        });
        try {
            if (panel_settings.settings_schema.has_key ("tray-apps")) {
                panel_settings.changed["tray-apps"].connect (() => {
                    GLib.Idle.add (() => {
                        refresh_items ();
                        return GLib.Source.REMOVE;
                    });
                });
            }
            if (panel_settings.settings_schema.has_key ("tray-pinned")) {
                panel_settings.changed["tray-pinned"].connect (() => {
                    GLib.Idle.add (() => {
                        refresh_items ();
                        return GLib.Source.REMOVE;
                    });
                });
            }
        } catch (Error e) {}

        gala = GalaIntegration.get_default ();
        gala.windows_updated.connect (() => {
            if (active_drag_item == null) {
                refresh_items ();
            } else {
                drag_pending_refresh = true;
            }
        });

        TrayDbusServices.get_default ().changed.connect (() => {
            if (active_drag_item == null) {
                refresh_items ();
            } else {
                drag_pending_refresh = true;
            }
        });

        add_events (Gdk.EventMask.SCROLL_MASK | Gdk.EventMask.SMOOTH_SCROLL_MASK);

        refresh_items ();
    }

    public Gee.ArrayList<int> get_existing_workspaces () {
        var list = new Gee.ArrayList<int> ();
        list.add (0); // Workspace 0 is always included (Начальный)

        for (int i = 1; i < gala.n_workspaces; i++) {
            if (gala.count_windows_on_workspace (i) > 0) {
                list.add (i);
            }
        }
        int cur = gala.active_workspace_index;
        if (cur > 0 && !list.contains (cur)) {
            list.add (cur);
        }
        list.sort ();
        return list;
    }

    public override bool scroll_event (Gdk.EventScroll event) {
        var existing = get_existing_workspaces ();
        if (existing.size <= 1) {
            return false;
        }

        double dy = 0;
        if (event.direction == Gdk.ScrollDirection.UP) {
            dy = -1.0;
        } else if (event.direction == Gdk.ScrollDirection.DOWN) {
            dy = 1.0;
        } else if (event.direction == Gdk.ScrollDirection.SMOOTH) {
            dy = event.delta_y;
        }

        if (dy == 0) {
            return false;
        }

        if (event.direction == Gdk.ScrollDirection.SMOOTH) {
            scroll_accum_y += dy;
            if (scroll_accum_y.abs () < 0.7) {
                return true;
            }
            dy = (scroll_accum_y > 0) ? 1.0 : -1.0;
            scroll_accum_y = 0;
        }

        int64 now = GLib.get_monotonic_time () / 1000;
        if (now - last_scroll_time_ms < 180) {
            return true;
        }
        last_scroll_time_ms = now;

        int cur = gala.active_workspace_index;
        if (dy < 0) {
            int prev_ws = -1;
            for (int i = existing.size - 1; i >= 0; i--) {
                if (existing[i] < cur) {
                    prev_ws = existing[i];
                    break;
                }
            }
            if (prev_ws >= 0) {
                gala.activate_workspace (prev_ws);
            }
            return true;
        } else if (dy > 0) {
            int next_ws = -1;
            for (int i = 0; i < existing.size; i++) {
                if (existing[i] > cur) {
                    next_ws = existing[i];
                    break;
                }
            }
            if (next_ws >= 0) {
                gala.activate_workspace (next_ws);
            }
            return true;
        }
        return false;
    }

    public static bool should_skip_window (TaskbarWindow win) {
        if (win.app_id.has_prefix ("window:") && win.wm_class.length == 0) {
            return true;
        }

        string win_id = win.app_id;
        if (win_id.length == 0 || win_id.has_prefix ("window:")) {
            if (win.wm_class.length > 0) {
                win_id = win.wm_class;
            }
        }

        if (win_id.length == 0 || win_id.has_prefix ("window:")) {
            return true;
        }

        // Ignore transient clipboard helper surfaces (e.g. wl-copy under Wayland/Mutter)
        if (win_id == "io.github.bugaevc.wl-clipboard" ||
            win_id == "io.github.bugaevc.wl-clipboard.desktop" ||
            win.wm_class == "io.github.bugaevc.wl-clipboard") {
            return true;
        }

        // Auxiliary / Picture-in-Picture windows should be kept and rendered separately
        if (GalaIntegration.is_auxiliary_or_pip_window (win)) {
            return false;
        }

        // If the window belongs to an app pinned in dock/taskbar, never skip it!
        try {
            var dock_s = new GLib.Settings ("io.elementary.dock");
            string[] raw_launchers = dock_s.get_strv ("launchers");
            if (raw_launchers_contains_static (raw_launchers, win_id) || (win.wm_class.length > 0 && raw_launchers_contains_static (raw_launchers, win.wm_class))) {
                return false;
            }
        } catch (Error e) {}

        var info = TaskbarItem.find_app_info (win_id);
        if (info == null && win.wm_class.length > 0 && win.wm_class != win_id) {
            info = TaskbarItem.find_app_info (win.wm_class);
        }
        if (info == null && win.sandboxed_app_id.length > 0) {
            info = TaskbarItem.find_app_info (win.sandboxed_app_id);
        }

        if (info != null && (info.get_nodisplay () || !info.should_show ())) {
            return true;
        }

        string[] test_ids = { win_id, win.wm_class, win.sandboxed_app_id };
        foreach (var tid in test_ids) {
            if (tid.length == 0) continue;
            string clean_id = tid;
            if (clean_id.has_suffix (".floating")) {
                clean_id = clean_id.substring (0, clean_id.length - 9);
            }
            if (clean_id.has_suffix (".desktop")) {
                clean_id = clean_id.substring (0, clean_id.length - 8);
            }
            var d_test = new GLib.DesktopAppInfo (clean_id + ".desktop");
            if (d_test == null) {
                d_test = new GLib.DesktopAppInfo (clean_id);
            }
            if (d_test != null && (d_test.get_nodisplay () || !d_test.should_show ())) {
                return true;
            }
        }

        return false;
    }

    public void refresh_items () {
        if (active_drag_item != null) {
            drag_pending_refresh = true;
            return;
        }

        string[] raw_launchers = dock_settings.get_strv ("launchers");
        var desired_order = new Gee.ArrayList<string> ();

        // 1. Add pinned launchers that are NOT currently running
        int unlaunched_pinned_count = 0;
        foreach (var l in raw_launchers) {
            if (l.length == 0) continue;
            var info = TaskbarItem.find_app_info (l);
            string canonical_id = (info != null) ? info.get_id () : l;

            // If routed to tray, do not show on main taskbar
            if (TaskbarItem.is_app_tray_app (canonical_id) || TaskbarItem.is_app_tray_pinned (canonical_id)) {
                continue;
            }

            // If the app is currently running, it appears in its workspace section instead of pinned
            var wins = gala.get_windows_for_app (canonical_id);
            if (wins.size == 0 && canonical_id != l) {
                wins = gala.get_windows_for_app (l);
            }
            if (wins.size > 0) {
                continue;
            }

            string key = "pinned:" + canonical_id;
            if (!desired_order.contains (key)) {
                desired_order.add (key);
                unlaunched_pinned_count++;
            }
        }

        // 2. Collect running unpinned windows grouped by workspace
        var ws_apps = new Gee.HashMap<int, Gee.ArrayList<string>> ();
        var ws_aux_wins = new Gee.HashMap<int, Gee.ArrayList<TaskbarWindow>> ();
        var sorted_workspaces = new Gee.ArrayList<int> ();

        foreach (var win in gala.windows) {
            if (should_skip_window (win)) {
                continue;
            }

            string win_id = win.app_id;
            if (win_id.length == 0 || win_id.has_prefix ("window:")) {
                if (win.wm_class.length > 0) {
                    win_id = win.wm_class;
                }
            }

            if (win_id.length == 0 || win_id.has_prefix ("window:")) {
                continue;
            }

            var info = TaskbarItem.find_app_info (win_id);
            if (info == null && win.wm_class.length > 0 && win.wm_class != win_id) {
                info = TaskbarItem.find_app_info (win.wm_class);
            }
            if (info == null && win.sandboxed_app_id.length > 0) {
                info = TaskbarItem.find_app_info (win.sandboxed_app_id);
            }

            bool is_pinned_app = raw_launchers_contains (raw_launchers, win_id) || (win.wm_class.length > 0 && raw_launchers_contains (raw_launchers, win.wm_class));
            if (!is_pinned_app && !GalaIntegration.is_auxiliary_or_pip_window (win) && info != null && (info.get_nodisplay () || !info.should_show ())) {
                continue;
            }

            string canonical_id = (info != null) ? info.get_id () : win_id;

            // If routed to tray, do not show on main taskbar
            if (TaskbarItem.is_app_tray_app (canonical_id) || TaskbarItem.is_app_tray_pinned (canonical_id) ||
                (win.wm_class.length > 0 && (TaskbarItem.is_app_tray_app (win.wm_class) || TaskbarItem.is_app_tray_pinned (win.wm_class)))) {
                continue;
            }

            // Skip unmapped/off-workspace ghost windows (e.g. stale xdg-desktop-portal-gtk file dialogs with workspace_index == -1)
            if (win.workspace_index < 0 && !win.on_all_workspaces) {
                continue;
            }

            int ws = win.workspace_index;

            if (!sorted_workspaces.contains (ws)) {
                sorted_workspaces.add (ws);
            }

            if (GalaIntegration.is_auxiliary_or_pip_window (win)) {
                if (!ws_aux_wins.has_key (ws)) {
                    ws_aux_wins[ws] = new Gee.ArrayList<TaskbarWindow> ();
                }
                ws_aux_wins[ws].add (win);
            } else {
                if (!ws_apps.has_key (ws)) {
                    ws_apps[ws] = new Gee.ArrayList<string> ();
                }
                if (!ws_apps[ws].contains (canonical_id)) {
                    ws_apps[ws].add (canonical_id);
                }
            }
        }
        sorted_workspaces.sort ();

        // 3. Build workspace sections if any running apps exist or all pinned are launched
        if (sorted_workspaces.size > 0 || unlaunched_pinned_count == 0) {
            // First separator: separates Pinned from Workspaces, or stays at screen edge before WS 0
            if (unlaunched_pinned_count > 0) {
                desired_order.add ("sep:pinned");
            } else {
                desired_order.add ("sep:slot:0");
            }

            for (int i = 0; i < sorted_workspaces.size; i++) {
                int ws = sorted_workspaces[i];
                if (i > 0) {
                    desired_order.add ("sep:slot:%d".printf (i));
                }

                if (ws_apps.has_key (ws)) {
                    foreach (var app_id in ws_apps[ws]) {
                        desired_order.add ("ws:%d:%s".printf (ws, app_id));
                    }
                }

                if (ws_aux_wins.has_key (ws)) {
                    foreach (var aux_win in ws_aux_wins[ws]) {
                        string win_id = aux_win.app_id.length > 0 && !aux_win.app_id.has_prefix ("window:") ? aux_win.app_id : aux_win.wm_class;
                        var info = TaskbarItem.find_app_info (win_id);
                        string canonical_id = (info != null) ? info.get_id () : win_id;
                        desired_order.add ("aux:ws:%d:%s:%s".printf (ws, aux_win.uid.to_string (), canonical_id));
                    }
                }
            }

            // Target for new workspace at the end
            desired_order.add ("target:new_ws");
        }

        // 4. Reuse widgets whose workspace index shifted dynamically (e.g. Gala empty workspace insert/remove)
        foreach (var new_key in desired_order) {
            if (!new_key.has_prefix ("ws:") || all_widgets.has_key (new_key)) continue;
            int c1 = new_key.index_of (":");
            int c2 = new_key.index_of (":", c1 + 1);
            if (c2 < 0) continue;
            int new_ws = int.parse (new_key.substring (c1 + 1, c2 - c1 - 1));
            string app_suffix = new_key.substring (c2); // ":<app_id>"

            string? matched_old_key = null;
            foreach (var old_key in all_widgets.keys) {
                if (!desired_order.contains (old_key) && old_key.has_prefix ("ws:") && old_key.has_suffix (app_suffix)) {
                    int oc2 = old_key.index_of (":", 3);
                    if (oc2 >= 0 && old_key.substring (oc2) == app_suffix) {
                        matched_old_key = old_key;
                        break;
                    }
                }
            }
            if (matched_old_key != null) {
                var w = all_widgets[matched_old_key];
                all_widgets.unset (matched_old_key);
                all_widgets[new_key] = w;
                var ti = unwrap_taskbar_item (w);
                if (ti != null) {
                    ti.workspace_index = new_ws;
                }
            }
        }

        // 4b. Remove widgets no longer in desired_order
        var keys_to_remove = new Gee.ArrayList<string> ();
        foreach (var entry in all_widgets.entries) {
            string key = entry.key;
            if (!desired_order.contains (key)) {
                keys_to_remove.add (key);
            }
        }

        foreach (var key in keys_to_remove) {
            var widget = all_widgets[key];
            all_widgets.unset (key);
            var slot = widget as AnimatedSlot;
            if (slot != null && initial_sync_done && slot.get_realized ()) {
                bool removed = false;
                uint fallback_id = 0;
                slot.collapsed.connect (() => {
                    if (fallback_id != 0) {
                        GLib.Source.remove (fallback_id);
                        fallback_id = 0;
                    }
                    if (!removed && slot.get_parent () == this) {
                        removed = true;
                        remove (slot);
                        slot.destroy ();
                    }
                });
                fallback_id = GLib.Timeout.add (350, () => {
                    fallback_id = 0;
                    if (!removed && slot.get_parent () == this) {
                        removed = true;
                        remove (slot);
                        slot.destroy ();
                    }
                    return GLib.Source.REMOVE;
                });
                slot.collapse ();
            } else {
                remove (widget);
                widget.destroy ();
            }
        }

        // 5. Create new widgets and update state
        string? active_potential_key = get_active_potential_target_key (sorted_workspaces, unlaunched_pinned_count);

        foreach (var key in desired_order) {
            Gtk.Widget widget;
            if (all_widgets.has_key (key)) {
                widget = all_widgets[key];
            } else {
                widget = create_widget_for_key (key);
                all_widgets[key] = widget;
                add (widget);
                widget.show ();
            }

            var item = unwrap_taskbar_item (widget);
            if (item != null) {
                if (key.has_prefix ("pinned:")) {
                    string app_id = key.substring (7);
                    item.update_state (gala.get_windows_for_app (app_id));
                } else if (key.has_prefix ("aux:ws:")) {
                    var single_win = new Gee.ArrayList<TaskbarWindow> ();
                    var win = gala.find_window (item.auxiliary_uid);
                    if (win != null) {
                        single_win.add (win);
                        item.set_auxiliary_title (win.title);
                    }
                    item.update_state (single_win);
                } else if (key.has_prefix ("ws:")) {
                    int first_colon = key.index_of (":");
                    int second_colon = key.index_of (":", first_colon + 1);
                    int ws_idx = int.parse (key.substring (first_colon + 1, second_colon - first_colon - 1));
                    string app_id = key.substring (second_colon + 1);
                    item.update_state (gala.get_windows_for_app_on_workspace (app_id, ws_idx));
                }
            } else if (widget is TaskbarEmptyWorkspaceSlot) {
                var slot = (TaskbarEmptyWorkspaceSlot) widget;
                slot.set_active (gala.active_workspace_index == slot.workspace_index);
            } else if (widget is TaskbarSeparator) {
                var sep = (TaskbarSeparator) widget;
                int target_ws = -1;
                if (key.has_prefix ("sep:slot:")) {
                    int slot_idx = int.parse (key.substring (9));
                    if (slot_idx < sorted_workspaces.size) {
                        sep.workspace_index = sorted_workspaces[slot_idx];
                        if (slot_idx > 0) {
                            int prev_ws = sorted_workspaces[slot_idx - 1];
                            int next_ws = sorted_workspaces[slot_idx];
                            for (int w = prev_ws + 1; w < next_ws; w++) {
                                if (gala.count_windows_on_workspace (w) > 0) {
                                    target_ws = w;
                                    break;
                                }
                            }
                            if (target_ws < 0 && next_ws > prev_ws + 1) {
                                target_ws = prev_ws + 1;
                            }
                        }
                    } else {
                        sep.workspace_index = 0;
                    }
                } else if (key == "sep:pinned") {
                    sep.workspace_index = 0;
                    if (sorted_workspaces.size > 0 && sorted_workspaces[0] > 0) {
                        for (int w = 0; w < sorted_workspaces[0]; w++) {
                            if (gala.count_windows_on_workspace (w) > 0) {
                                target_ws = w;
                                break;
                            }
                        }
                        if (target_ws < 0) {
                            target_ws = 0;
                        }
                    }
                }
                sep.target_existing_workspace = target_ws;
                sep.set_active (key == active_potential_key);
            } else if (widget is TaskbarNewWorkspaceTarget) {
                var nwt = (TaskbarNewWorkspaceTarget) widget;
                int target_ws = -1;
                int max_ws = (sorted_workspaces.size > 0) ? sorted_workspaces[sorted_workspaces.size - 1] : -1;
                for (int w = max_ws + 1; w < gala.n_workspaces; w++) {
                    if (gala.count_windows_on_workspace (w) > 0) {
                        target_ws = w;
                        break;
                    }
                }
                if (target_ws < 0) {
                    int last_ws = gala.n_workspaces - 1;
                    if (last_ws > max_ws && gala.count_windows_on_workspace (last_ws) == 0) {
                        target_ws = last_ws;
                    }
                }
                nwt.target_existing_workspace = target_ws;
                nwt.set_active (key == active_potential_key);
            }
        }

        // 6. Reorder children in container only if order changed
        bool order_changed = false;
        if (current_order.size != desired_order.size) {
            order_changed = true;
        } else {
            for (int i = 0; i < desired_order.size; i++) {
                if (current_order[i] != desired_order[i]) {
                    order_changed = true;
                    break;
                }
            }
        }

        if (order_changed) {
            current_order.clear ();
            current_order.add_all (desired_order);
            var current_desired = new Gee.ArrayList<Gtk.Widget> ();
            foreach (var ch in get_children ()) {
                if (all_widgets.values.contains (ch)) {
                    current_desired.add (ch);
                }
            }
            bool relative_order_changed = (current_desired.size != desired_order.size);
            if (!relative_order_changed) {
                for (int i = 0; i < desired_order.size; i++) {
                    if (all_widgets[desired_order[i]] != current_desired[i]) {
                        relative_order_changed = true;
                        break;
                    }
                }
            }
            if (relative_order_changed) {
                // Remember which surviving widget each collapsing slot sits after so it never jumps to the end
                var collapsing_after = new Gee.ArrayList<Gtk.Widget?> ();
                var collapsing_slots = new Gee.ArrayList<AnimatedSlot> ();
                Gtk.Widget? last_surviving = null;
                foreach (var ch in get_children ()) {
                    var cs = ch as AnimatedSlot;
                    if (cs != null && cs.is_collapsing) {
                        collapsing_slots.add (cs);
                        collapsing_after.add (last_surviving);
                    } else if (all_widgets.values.contains (ch)) {
                        last_surviving = ch;
                    }
                }

                int pos = 0;
                foreach (var key in desired_order) {
                    if (all_widgets.has_key (key)) {
                        reorder_child (all_widgets[key], pos);
                        pos++;
                    }
                }

                for (int i = 0; i < collapsing_slots.size; i++) {
                    var cs = collapsing_slots[i];
                    var anchor = collapsing_after[i];
                    int target_pos = 0;
                    if (anchor != null) {
                        int idx = 0;
                        foreach (var ch in get_children ()) {
                            if (ch == anchor) {
                                target_pos = idx + 1;
                                break;
                            }
                            idx++;
                        }
                    }
                    reorder_child (cs, target_pos);
                }
            }
        }

        if (desired_order.size > 0 || gala.windows.size > 0) {
            initial_sync_done = true;
        }
    }

    private string? get_active_potential_target_key (Gee.ArrayList<int> sorted_workspaces, int unlaunched_pinned_count) {
        int cur_ws = gala.active_workspace_index;
        if (sorted_workspaces.contains (cur_ws)) {
            return null;
        }

        string first_sep_key = (unlaunched_pinned_count > 0) ? "sep:pinned" : "sep:slot:0";

        if (cur_ws == 0) {
            return first_sep_key;
        }

        if (sorted_workspaces.size == 0) {
            return "target:new_ws";
        }

        int max_ws = sorted_workspaces[sorted_workspaces.size - 1];
        if (cur_ws > max_ws) {
            return "target:new_ws";
        }

        for (int i = 0; i < sorted_workspaces.size; i++) {
            if (sorted_workspaces[i] >= cur_ws) {
                return "sep:slot:%d".printf (i);
            }
        }

        return "target:new_ws";
    }

    private Gtk.Widget create_widget_for_key (string key) {
        if (key.has_prefix ("pinned:")) {
            string app_id = key.substring (7);
            var item = new TaskbarItem (app_id, -1, true);
            item.set_indicator_color_mode (get_indicator_color_mode ());
            connect_item_signals (item);
            return wrap_in_revealer (item, initial_sync_done);
        } else if (key.has_prefix ("aux:ws:")) {
            string rest = key.substring (7);
            int first_colon = rest.index_of (":");
            int second_colon = rest.index_of (":", first_colon + 1);
            int ws_idx = int.parse (rest.substring (0, first_colon));
            uint64 uid = (uint64) uint64.parse (rest.substring (first_colon + 1, second_colon - first_colon - 1));
            string app_id = rest.substring (second_colon + 1);

            var item = new TaskbarItem.for_auxiliary (app_id, ws_idx, uid);
            item.set_indicator_color_mode (get_indicator_color_mode ());
            connect_item_signals (item);
            return wrap_in_revealer (item, initial_sync_done);
        } else if (key.has_prefix ("ws:")) {
            int first_colon = key.index_of (":");
            int second_colon = key.index_of (":", first_colon + 1);
            int ws_idx = int.parse (key.substring (first_colon + 1, second_colon - first_colon - 1));
            string app_id = key.substring (second_colon + 1);
            var item = new TaskbarItem (app_id, ws_idx, false);
            item.set_indicator_color_mode (get_indicator_color_mode ());
            connect_item_signals (item);
            return wrap_in_revealer (item, initial_sync_done);
        } else if (key == "sep:pinned") {
            return new TaskbarSeparator (0, true);
        } else if (key.has_prefix ("sep:slot:")) {
            int slot_idx = int.parse (key.substring (9));
            return new TaskbarSeparator (slot_idx, slot_idx == 0);
        } else if (key.has_prefix ("sep:ws:")) {
            int ws_idx = int.parse (key.substring (7));
            return new TaskbarSeparator (ws_idx, ws_idx == 0);
        } else if (key.has_prefix ("empty:ws:")) {
            int ws_idx = int.parse (key.substring (9));
            return new TaskbarEmptyWorkspaceSlot (ws_idx);
        } else if (key == "target:new_ws") {
            return new TaskbarNewWorkspaceTarget ();
        }
        return new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
    }

    private void connect_item_signals (TaskbarItem item) {
        item.item_activated.connect (() => {
            foreach (var w in all_widgets.values) {
                var other = unwrap_taskbar_item (w);
                if (other != null && other != item) {
                    other.set_optimistic_focused (false);
                }
            }
        });

        item.pointer_drag_started.connect (on_drag_started);
        item.pointer_drag_motion.connect (on_drag_motion);
        item.pointer_drag_ended.connect (on_drag_ended);
    }

    public void on_drag_started (TaskbarItem item, double root_x, double root_y) {
        active_drag_item = item;
        current_hover_target = null;

        if (all_widgets.has_key ("target:new_ws")) {
            var nwt = all_widgets["target:new_ws"] as TaskbarNewWorkspaceTarget;
            if (nwt != null) {
                nwt.set_drag_active (true);
            }
        }
        var tray = TrayWidget.get_default ();
        if (tray != null) {
            tray.set_drag_active (true);
        }

        if (drag_watchdog_id != 0) {
            Source.remove (drag_watchdog_id);
        }
        drag_watchdog_id = Timeout.add (200, () => {
            if (active_drag_item == null) {
                drag_watchdog_id = 0;
                return Source.REMOVE;
            }
            unowned var win = get_window ();
            var display = Gdk.Display.get_default ();
            var seat = (display != null) ? display.get_default_seat () : null;
            var pointer = (seat != null) ? seat.get_pointer () : null;
            if (win != null && pointer != null) {
                int px, py;
                Gdk.ModifierType mask;
                win.get_device_position (pointer, out px, out py, out mask);
                if ((mask & Gdk.ModifierType.BUTTON1_MASK) == 0) {
                    var stuck = active_drag_item;
                    stuck.cancel_drag ();
                    cancel_active_drag ();
                    return Source.REMOVE;
                }
            }
            return Source.CONTINUE;
        });
    }

    private void cancel_active_drag () {
        if (drag_watchdog_id != 0) {
            Source.remove (drag_watchdog_id);
            drag_watchdog_id = 0;
        }
        clear_hover_target (current_hover_target);
        current_hover_target = null;
        active_drag_item = null;

        if (all_widgets.has_key ("target:new_ws")) {
            var nwt = all_widgets["target:new_ws"] as TaskbarNewWorkspaceTarget;
            if (nwt != null) {
                nwt.set_drag_active (false);
            }
        }
        var tray = TrayWidget.get_default ();
        if (tray != null) {
            tray.set_drag_active (false);
        }
        if (drag_pending_refresh) {
            drag_pending_refresh = false;
            refresh_items ();
        }
    }

    public void on_drag_motion (TaskbarItem item, double root_x, double root_y) {
        if (active_drag_item != item) return;

        Gtk.Widget? new_hover = find_drop_target_at (root_x);
        if (new_hover != current_hover_target) {
            clear_hover_target (current_hover_target);
            current_hover_target = new_hover;
            apply_hover_target (current_hover_target);
        }
    }

    public void on_drag_ended (TaskbarItem item, double root_x, double root_y) {
        if (active_drag_item != item) return;

        if (drag_watchdog_id != 0) {
            Source.remove (drag_watchdog_id);
            drag_watchdog_id = 0;
        }

        var target = current_hover_target;
        clear_hover_target (current_hover_target);
        current_hover_target = null;
        active_drag_item = null;

        if (all_widgets.has_key ("target:new_ws")) {
            var nwt = all_widgets["target:new_ws"] as TaskbarNewWorkspaceTarget;
            if (nwt != null) {
                nwt.set_drag_active (false);
            }
        }
        var tray = TrayWidget.get_default ();
        if (tray != null) {
            tray.set_drag_active (false);
        }

        if (item.is_pinned) {
            int bar_root_x, bar_root_y;
            if (get_window () != null) {
                get_window ().get_root_coords (0, 0, out bar_root_x, out bar_root_y);
                int bar_h = get_allocated_height ();
                if (root_y > bar_root_y + bar_h + 15 || root_y < bar_root_y - 15) {
                    if (item.is_tray_item) {
                        TaskbarItem.set_app_tray_pinned (item.app_id, false);
                        if (tray != null) tray.refresh_items ();
                    } else {
                        TaskbarItem.set_app_pinned (item.app_id, false);
                        refresh_items ();
                    }
                    return;
                }
            }
        }

        if (target != null) {
            execute_drop (item, target);
        } else if (drag_pending_refresh) {
            drag_pending_refresh = false;
            refresh_items ();
        }
    }

    private Gtk.Widget? find_drop_target_at (double root_x) {
        // 0. Check TrayWidget
        var tray = TrayWidget.get_default ();
        if (tray != null && tray.get_window () != null) {
            int tray_root_x, tray_root_y;
            tray.get_window ().get_root_coords (0, 0, out tray_root_x, out tray_root_y);
            Gtk.Allocation alloc;
            tray.get_allocation (out alloc);
            int tx = tray_root_x + alloc.x;
            int tw = alloc.width;
            if (tw > 0 && root_x >= tx - 8 && root_x <= tx + tw + 8) {
                return tray;
            }
        }
        if (get_window () == null) return null;
        int bar_root_x, bar_root_y;
        get_window ().get_root_coords (0, 0, out bar_root_x, out bar_root_y);

        double rel_x = root_x - bar_root_x;

        // 1. Right edge (new workspace target)
        if (all_widgets.has_key ("target:new_ws")) {
            var nwt = all_widgets["target:new_ws"];
            Gtk.Allocation alloc;
            nwt.get_allocation (out alloc);
            if (alloc.width > 0 && rel_x >= alloc.x - 6) {
                return nwt;
            }
        }

        // 2. Before pinned separator: "до закреплённых"
        int pinned_sep_x = -1;
        if (all_widgets.has_key ("sep:pinned")) {
            Gtk.Allocation sep_alloc;
            all_widgets["sep:pinned"].get_allocation (out sep_alloc);
            pinned_sep_x = sep_alloc.x + sep_alloc.width;
        } else if (all_widgets.has_key ("sep:slot:0")) {
            Gtk.Allocation sep_alloc;
            all_widgets["sep:slot:0"].get_allocation (out sep_alloc);
            pinned_sep_x = sep_alloc.x + sep_alloc.width;
        } else if (all_widgets.has_key ("sep:ws:0")) {
            Gtk.Allocation sep_alloc;
            all_widgets["sep:ws:0"].get_allocation (out sep_alloc);
            pinned_sep_x = sep_alloc.x + sep_alloc.width;
        }

        if (pinned_sep_x > 0 && rel_x <= pinned_sep_x + 6) {
            if (all_widgets.has_key ("sep:pinned")) {
                return all_widgets["sep:pinned"];
            } else if (all_widgets.has_key ("sep:slot:0")) {
                return all_widgets["sep:slot:0"];
            } else if (all_widgets.has_key ("sep:ws:0")) {
                return all_widgets["sep:ws:0"];
            }
        } else if (pinned_sep_x < 0 && rel_x <= 6) {
            foreach (var key in current_order) {
                if (key.has_prefix ("ws:0:") && all_widgets.has_key (key)) {
                    return all_widgets[key];
                }
            }
        }

        // 3. Check separators with generous hit area
        foreach (var key in current_order) {
            if (!key.has_prefix ("sep:")) continue;
            if (!all_widgets.has_key (key)) continue;

            var w = all_widgets[key];
            Gtk.Allocation alloc;
            w.get_allocation (out alloc);

            int center_x = alloc.x + alloc.width / 2;
            if ((rel_x - center_x).abs () <= 14) {
                return w;
            }
        }

        // 4. Check all other widgets
        foreach (var key in current_order) {
            if (key.has_prefix ("pinned:")) continue;
            if (!all_widgets.has_key (key)) continue;

            var w = all_widgets[key];
            Gtk.Allocation alloc;
            w.get_allocation (out alloc);

            if (rel_x >= alloc.x && rel_x <= alloc.x + alloc.width) {
                var unwrapped = unwrap_taskbar_item (w);
                return (unwrapped != null) ? unwrapped : w;
            }
        }

        return null;
    }

    private void clear_hover_target (Gtk.Widget? target) {
        if (target == null) return;
        if (target is TrayWidget) {
            ((TrayWidget) target).set_drag_hover (false);
        } else if (target is TaskbarSeparator) {
            ((TaskbarSeparator) target).set_drag_hover (false);
        } else if (target is TaskbarEmptyWorkspaceSlot) {
            ((TaskbarEmptyWorkspaceSlot) target).set_drag_hover (false);
        } else if (target is TaskbarNewWorkspaceTarget) {
            ((TaskbarNewWorkspaceTarget) target).set_drag_hover (false);
        } else if (target is TaskbarItem) {
            target.get_style_context ().remove_class ("drag-hover");
        }
    }

    private void apply_hover_target (Gtk.Widget? target) {
        if (target == null) return;
        if (target is TrayWidget) {
            ((TrayWidget) target).set_drag_hover (true);
        } else if (target is TaskbarSeparator) {
            ((TaskbarSeparator) target).set_drag_hover (true);
        } else if (target is TaskbarEmptyWorkspaceSlot) {
            ((TaskbarEmptyWorkspaceSlot) target).set_drag_hover (true);
        } else if (target is TaskbarNewWorkspaceTarget) {
            ((TaskbarNewWorkspaceTarget) target).set_drag_hover (true);
        } else if (target is TaskbarItem) {
            target.get_style_context ().add_class ("drag-hover");
        }
    }

    public void execute_drop (TaskbarItem item, Gtk.Widget target) {
        if (target is TrayWidget || (target is TaskbarItem && ((TaskbarItem) target).is_tray_item)) {
            if (item.is_tray_item) {
                return;
            }
            TaskbarItem.set_app_tray_app (item.app_id, true);
            if (item.is_pinned) {
                TaskbarItem.set_app_pinned (item.app_id, false);
                TaskbarItem.set_app_tray_pinned (item.app_id, true);
            }
            refresh_items ();
            var tray = TrayWidget.get_default ();
            if (tray != null) {
                tray.refresh_items ();
            }
            return;
        }

        if (item.is_tray_item) {
            TaskbarItem.set_app_tray_app (item.app_id, false);
            TaskbarItem.set_app_tray_pinned (item.app_id, false);
            var tray = TrayWidget.get_default ();
            if (tray != null) {
                tray.refresh_items ();
            }
        }

        TaskbarWindow? win_to_move = null;
        var gala_inst = GalaIntegration.get_default ();

        if (item.is_auxiliary && item.auxiliary_uid != 0) {
            win_to_move = gala_inst.find_window (item.auxiliary_uid);
        } else if (item.workspace_index >= 0) {
            var wins = gala_inst.get_windows_for_app_on_workspace (item.app_id, item.workspace_index);
            if (wins.size > 0) {
                win_to_move = wins[0];
                foreach (var w in wins) {
                    if (w.has_focus) {
                        win_to_move = w;
                        break;
                    }
                }
            }
        } else {
            var wins = gala_inst.get_windows_for_app (item.app_id);
            if (wins.size > 0) {
                win_to_move = wins[0];
                foreach (var w in wins) {
                    if (w.has_focus) {
                        win_to_move = w;
                        break;
                    }
                }
            }
        }

        if (win_to_move == null) {
            if (item.is_tray_item && item.is_pinned) {
                TaskbarItem.set_app_pinned (item.app_id, true);
                refresh_items ();
            }
            return;
        }

        int from_ws = item.workspace_index;
        if (from_ws > 0 && gala_inst.count_windows_on_workspace (from_ws) <= 1) {
            bool is_neighboring = false;
            if (target is TaskbarSeparator) {
                var sep = (TaskbarSeparator) target;
                if (sep.target_existing_workspace == from_ws) {
                    is_neighboring = true;
                } else {
                    int insert_idx = sep.workspace_index;
                    if (insert_idx == from_ws || insert_idx == from_ws + 1) {
                        is_neighboring = true;
                    }
                }
            } else if (target is TaskbarNewWorkspaceTarget) {
                var nwt = (TaskbarNewWorkspaceTarget) target;
                if (nwt.target_existing_workspace == from_ws) {
                    is_neighboring = true;
                } else {
                    int max_ws = -1;
                    foreach (var w in gala_inst.windows) {
                        if (should_skip_window (w)) continue;
                        if (w.workspace_index > max_ws) {
                            max_ws = w.workspace_index;
                        }
                    }
                    if (from_ws == max_ws) {
                        is_neighboring = true;
                    }
                }
            }

            if (is_neighboring) {
                if (target is TaskbarSeparator) {
                    ((TaskbarSeparator) target).shake ();
                } else if (target is TaskbarNewWorkspaceTarget) {
                    ((TaskbarNewWorkspaceTarget) target).shake ();
                }
                var display = Gdk.Display.get_default ();
                if (display != null) {
                    display.beep ();
                }
                refresh_items ();
                return;
            }
        }

        int target_ws = -1;

        if (target is TaskbarNewWorkspaceTarget) {
            var nwt = (TaskbarNewWorkspaceTarget) target;
            if (nwt.target_existing_workspace >= 0) {
                gala_inst.move_window_to_workspace (win_to_move.uid, nwt.target_existing_workspace);
                gala_inst.activate_workspace (nwt.target_existing_workspace);
            } else {
                int empty_ws = gala_inst.find_empty_workspace ();
                if (empty_ws >= 0) {
                    gala_inst.move_window_to_workspace (win_to_move.uid, empty_ws);
                    gala_inst.activate_workspace (empty_ws);
                } else {
                    gala_inst.move_window_to_new_workspace_at.begin (win_to_move.uid, item.workspace_index, gala_inst.n_workspaces);
                }
            }
            gala_inst.queue_sync ();
            return;
        } else if (target is TaskbarSeparator) {
            var sep = (TaskbarSeparator) target;
            if (sep.target_existing_workspace >= 0) {
                gala_inst.move_window_to_workspace (win_to_move.uid, sep.target_existing_workspace);
                gala_inst.activate_workspace (sep.target_existing_workspace);
                gala_inst.queue_sync ();
            } else {
                gala_inst.move_window_to_new_workspace_at.begin (win_to_move.uid, item.workspace_index, sep.workspace_index);
            }
            return;
        } else if (target is TaskbarEmptyWorkspaceSlot) {
            target_ws = ((TaskbarEmptyWorkspaceSlot) target).workspace_index;
            if (item.workspace_index < 0 || target_ws != item.workspace_index) {
                gala_inst.move_window_to_workspace (win_to_move.uid, target_ws);
                gala_inst.activate_workspace (target_ws);
                gala_inst.queue_sync ();
            }
            return;
        } else if (target is TaskbarItem) {
            target_ws = ((TaskbarItem) target).workspace_index;
            if (target_ws >= 0 && (item.workspace_index < 0 || target_ws != item.workspace_index)) {
                gala_inst.move_window_to_workspace (win_to_move.uid, target_ws);
                gala_inst.activate_workspace (target_ws);
                gala_inst.queue_sync ();
            }
            return;
        }
    }

    public string get_indicator_color_mode () {
        try {
            if (panel_settings.settings_schema.has_key ("indicator-color-mode")) {
                return panel_settings.get_string ("indicator-color-mode");
            }
        } catch (Error e) {}
        return "default";
    }

    public void update_indicator_colors () {
        string mode = get_indicator_color_mode ();
        foreach (var w in all_widgets.values) {
            var item = unwrap_taskbar_item (w);
            if (item != null) {
                item.set_indicator_color_mode (mode);
            }
        }
    }

    public static bool raw_launchers_contains_static (string[] raw_launchers, string app_id) {
        var target_info = TaskbarItem.find_app_info (app_id);
        string target_canonical = (target_info != null) ? target_info.get_id () : app_id;
        string target_base = target_canonical.has_suffix (".desktop") ? target_canonical.substring (0, target_canonical.length - 8) : target_canonical;

        foreach (var l in raw_launchers) {
            if (l == app_id || l == target_canonical) {
                return true;
            }
            var l_info = TaskbarItem.find_app_info (l);
            if (l_info != null && target_info != null && l_info.get_id () == target_info.get_id ()) {
                return true;
            }
            string l_base = l.has_suffix (".desktop") ? l.substring (0, l.length - 8) : l;
            if (l_base.ascii_casecmp (target_base) == 0) {
                return true;
            }
        }
        return false;
    }

    private bool raw_launchers_contains (string[] raw_launchers, string app_id) {
        return raw_launchers_contains_static (raw_launchers, app_id);
    }
}

public class TrayWidget : Gtk.Box {
    private static weak TrayWidget? instance = null;
    public static TrayWidget? get_default () {
        return instance;
    }

    private Gee.HashMap<string, TaskbarItem> items = new Gee.HashMap<string, TaskbarItem> ();
    private Gee.ArrayList<string> current_order = new Gee.ArrayList<string> ();
    private Gtk.Box placeholder;
    private bool is_drag_active = false;
    private GalaIntegration gala;
    private GLib.Settings? panel_settings = null;
    private uint update_timer_id = 0;
    private uint sni_grace_timer_id = 0;
    private bool initial_sync_done = false;
    private Gee.HashSet<string> apps_with_window_open = new Gee.HashSet<string> ();
    private Gee.HashMap<string, int64?> sni_close_grace_start = new Gee.HashMap<string, int64?> ();
    private const int64 SNI_CLOSE_GRACE_US = 1500000;

    public TrayWidget () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 4);
    }

    construct {
        instance = this;
        valign = Gtk.Align.CENTER;
        halign = Gtk.Align.END;
        hexpand = false;
        vexpand = false;
        margin_end = 4;
        spacing = 4;

        var ctx = get_style_context ();
        ctx.add_class ("taskbar-tray");

        placeholder = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        placeholder.set_size_request (26, 26);
        placeholder.get_style_context ().add_class ("taskbar-tray-placeholder");
        placeholder.no_show_all = true;
        placeholder.hide ();
        pack_start (placeholder, false, false, 0);

        gala = GalaIntegration.get_default ();
        gala.windows_updated.connect (() => {
            schedule_refresh ();
        });

        TrayDbusServices.get_default ().changed.connect (() => {
            schedule_refresh ();
        });

        try {
            var src = GLib.SettingsSchemaSource.get_default ();
            if (src != null && src.lookup ("io.elementary.desktop.wingpanel", true) != null) {
                panel_settings = new GLib.Settings ("io.elementary.desktop.wingpanel");
                panel_settings.changed.connect ((key) => {
                    if (key == "tray-apps" || key == "tray-pinned") {
                        schedule_refresh ();
                    } else if (key == "indicator-color-mode") {
                        update_indicator_colors ();
                    }
                });
            }
        } catch (Error e) {}

        refresh_items ();

        destroy.connect (() => {
            if (update_timer_id != 0) {
                GLib.Source.remove (update_timer_id);
                update_timer_id = 0;
            }
            if (sni_grace_timer_id != 0) {
                GLib.Source.remove (sni_grace_timer_id);
                sni_grace_timer_id = 0;
            }
        });
    }

    public void set_drag_active (bool active) {
        is_drag_active = active;
        if (active) {
            if (items.size == 0) {
                placeholder.show ();
                show ();
            }
        } else {
            placeholder.hide ();
            if (items.size == 0) {
                hide ();
            }
        }
    }

    public void set_drag_hover (bool hover) {
        var ctx = get_style_context ();
        if (hover) {
            ctx.add_class ("drag-hover");
        } else {
            ctx.remove_class ("drag-hover");
        }
    }

    private void schedule_refresh () {
        if (update_timer_id != 0) {
            GLib.Source.remove (update_timer_id);
            update_timer_id = 0;
        }
        update_timer_id = GLib.Timeout.add (50, () => {
            update_timer_id = 0;
            refresh_items ();
            return GLib.Source.REMOVE;
        });
    }

    public void refresh_items () {
        var desired_apps = new Gee.ArrayList<string> ();

        // 1. Pinned tray apps
        try {
            if (panel_settings != null && panel_settings.settings_schema.has_key ("tray-pinned")) {
                string[] pinned = panel_settings.get_strv ("tray-pinned");
                foreach (var p in pinned) {
                    if (p.length == 0) continue;
                    var info = TaskbarItem.find_app_info (p);
                    string cid = (info != null) ? info.get_id () : p;
                    if (!desired_apps.contains (cid)) {
                        desired_apps.add (cid);
                    }
                }
            }
        } catch (Error e) {}

        // 2. Running tray apps
        foreach (var win in gala.windows) {
            if (TaskbarWidget.should_skip_window (win)) continue;

            string win_id = win.app_id;
            if (win_id.length == 0 || win_id.has_prefix ("window:")) {
                if (win.wm_class.length > 0) win_id = win.wm_class;
            }
            if (win_id.length == 0 || win_id.has_prefix ("window:")) continue;

            var info = TaskbarItem.find_app_info (win_id);
            if (info == null && win.wm_class.length > 0 && win.wm_class != win_id) {
                info = TaskbarItem.find_app_info (win.wm_class);
            }
            string cid = (info != null) ? info.get_id () : win_id;

            bool is_tray = TaskbarItem.is_app_tray_app (cid) || TaskbarItem.is_app_tray_pinned (cid) ||
                           (win.wm_class.length > 0 && (TaskbarItem.is_app_tray_app (win.wm_class) || TaskbarItem.is_app_tray_pinned (win.wm_class)));
            if (is_tray && !desired_apps.contains (cid)) {
                desired_apps.add (cid);
            }
        }

        // 3. Background SNI apps (minimized to tray without an open Gala window)
        int64 now_us = GLib.get_monotonic_time ();
        int64 min_grace_remaining_us = -1;
        var active_sni_cids = new Gee.HashSet<string> ();

        foreach (var sni in TrayDbusServices.get_default ().get_active_app_sni_items ()) {
            string cid = sni.canonical_app_id;
            if (cid.length == 0) continue;
            active_sni_cids.add (cid);
            // Only show in tray if explicitly in tray-apps/tray-pinned OR if it has no open window on the taskbar
            bool is_tray = TaskbarItem.is_app_tray_app (cid) || TaskbarItem.is_app_tray_pinned (cid) ||
                           (sni.sni_id.length > 0 && (TaskbarItem.is_app_tray_app (sni.sni_id) || TaskbarItem.is_app_tray_pinned (sni.sni_id)));
            if (is_tray) {
                apps_with_window_open.remove (cid);
                sni_close_grace_start.unset (cid);
                if (!desired_apps.contains (cid)) {
                    desired_apps.add (cid);
                }
                continue;
            }

            bool has_taskbar_window = gala.get_windows_for_app (cid).size > 0;
            if (has_taskbar_window) {
                apps_with_window_open.add (cid);
                sni_close_grace_start.unset (cid);
                continue;
            }

            // Delay showing non-tray SNI items that just lost their last window so closing
            // Electron/Chromium apps (e.g. Antigravity) don't flash in the tray while exiting.
            if (apps_with_window_open.contains (cid)) {
                if (!sni_close_grace_start.has_key (cid)) {
                    sni_close_grace_start[cid] = now_us;
                }
                int64 elapsed_us = now_us - sni_close_grace_start[cid];
                if (elapsed_us < SNI_CLOSE_GRACE_US) {
                    int64 rem_us = SNI_CLOSE_GRACE_US - elapsed_us;
                    if (min_grace_remaining_us < 0 || rem_us < min_grace_remaining_us) {
                        min_grace_remaining_us = rem_us;
                    }
                    continue;
                }
            }

            if (!desired_apps.contains (cid)) {
                desired_apps.add (cid);
            }
        }

        // Clean up tracking for SNI items that have exited
        var stale_open = new Gee.ArrayList<string> ();
        foreach (var cid in apps_with_window_open) {
            if (!active_sni_cids.contains (cid)) {
                stale_open.add (cid);
            }
        }
        foreach (var cid in stale_open) {
            apps_with_window_open.remove (cid);
        }
        var stale_grace = new Gee.ArrayList<string> ();
        foreach (var cid in sni_close_grace_start.keys) {
            if (!active_sni_cids.contains (cid)) {
                stale_grace.add (cid);
            }
        }
        foreach (var cid in stale_grace) {
            sni_close_grace_start.unset (cid);
        }

        if (sni_grace_timer_id != 0) {
            GLib.Source.remove (sni_grace_timer_id);
            sni_grace_timer_id = 0;
        }
        if (min_grace_remaining_us >= 0) {
            uint wait_ms = (uint) (min_grace_remaining_us / 1000) + 30;
            sni_grace_timer_id = GLib.Timeout.add (wait_ms, () => {
                sni_grace_timer_id = 0;
                refresh_items ();
                return GLib.Source.REMOVE;
            });
        }

        // Remove old items
        var to_remove = new Gee.ArrayList<string> ();
        foreach (var id in items.keys) {
            if (!desired_apps.contains (id)) {
                to_remove.add (id);
            }
        }
        foreach (var id in to_remove) {
            var item = items[id];
            items.unset (id);
            var slot = item.get_parent () as TaskbarWidget.AnimatedSlot;
            if (slot != null && initial_sync_done && slot.get_realized ()) {
                slot.collapsed.connect (() => {
                    if (slot.get_parent () == this) {
                        remove (slot);
                        slot.destroy ();
                        if (items.size == 0 && !is_drag_active && get_children ().length () <= 1) {
                            hide ();
                        }
                    }
                });
                slot.collapse ();
            } else if (slot != null) {
                remove (slot);
                slot.destroy ();
            } else {
                remove (item);
                item.destroy ();
            }
        }

        // Add or reorder items
        int pos = 0;
        foreach (var id in desired_apps) {
            bool pinned = TaskbarItem.is_app_tray_pinned (id);
            TaskbarItem item;
            if (items.has_key (id)) {
                item = items[id];
                var slot = item.get_parent ();
                reorder_child (slot != null ? slot : item, pos);
            } else {
                item = new TaskbarItem (id, -1, pinned, true);
                string color_mode = "default";
                try {
                    if (panel_settings != null && panel_settings.settings_schema.has_key ("indicator-color-mode")) {
                        color_mode = panel_settings.get_string ("indicator-color-mode");
                    }
                } catch (Error e) {}
                item.set_indicator_color_mode (color_mode);
                items[id] = item;

                var slot = new TaskbarWidget.AnimatedSlot (item, initial_sync_done);
                pack_start (slot, false, false, 0);
                reorder_child (slot, pos);

                var tb = TaskbarWidget.get_default ();
                if (tb != null) {
                    item.pointer_drag_started.connect (tb.on_drag_started);
                    item.pointer_drag_motion.connect (tb.on_drag_motion);
                    item.pointer_drag_ended.connect (tb.on_drag_ended);
                }
            }
            pos++;
        }

        current_order = desired_apps;
        update_items_state ();
        update_indicator_colors ();

        if (items.size > 0 || get_children ().length () > 1) {
            placeholder.hide ();
            show_all ();
        } else {
            if (!is_drag_active) {
                hide ();
            }
        }
        if (desired_apps.size > 0 || gala.windows.size > 0) {
            initial_sync_done = true;
        }
    }

    public void update_items_state () {
        foreach (var entry in items.entries) {
            string app_id = entry.key;
            var item = entry.value;

            var wins = gala.get_windows_for_app (app_id);
            item.update_state (wins);
        }
    }

    public void update_indicator_colors () {
        string mode = "default";
        try {
            if (panel_settings != null && panel_settings.settings_schema.has_key ("indicator-color-mode")) {
                mode = panel_settings.get_string ("indicator-color-mode");
            }
        } catch (Error e) {}
        foreach (var item in items.values) {
            item.set_indicator_color_mode (mode);
        }
    }
}

}
