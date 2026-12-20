/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * GalaIntegration: D-Bus communication with Gala DesktopIntegration
 */

namespace Wingpanel.Widgets {

[DBus (name = "org.pantheon.gala")]
public interface GalaDBus : GLib.Object {
    public abstract async void perform_action (int32 type) throws GLib.DBusError, GLib.IOError;
}

[DBus (name = "org.pantheon.gala.DesktopIntegration")]
public interface GalaDesktopIntegration : GLib.Object {
    public struct RunningApplication {
        string app_id;
        GLib.HashTable<string, Variant> details;
    }

    public struct WindowInfo {
        uint64 uid;
        GLib.HashTable<string, Variant> properties;
    }

    public signal void running_applications_changed ();
    public signal void windows_changed ();
    public signal void active_workspace_changed ();

    public abstract async RunningApplication[] get_running_applications () throws GLib.DBusError, GLib.IOError;
    public abstract async WindowInfo[] get_windows () throws GLib.DBusError, GLib.IOError;
    public abstract async void show_windows_for (string app_id) throws GLib.DBusError, GLib.IOError;
    public abstract async void focus_window (uint64 uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void minimize_window (uint64 uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void close_window (uint64 uid) throws GLib.DBusError, GLib.IOError;
    public abstract async void activate_workspace (int32 index) throws GLib.DBusError, GLib.IOError;
    public abstract async int32 get_active_workspace () throws GLib.DBusError, GLib.IOError;
    public abstract async void move_window_to_workspace (uint64 uid, int32 index) throws GLib.DBusError, GLib.IOError;
    public abstract async int32 get_n_workspaces () throws GLib.DBusError, GLib.IOError;
    public abstract async void reorder_workspace (int32 index, int32 new_index) throws GLib.DBusError, GLib.IOError;
    public abstract async void insert_workspace (int32 index) throws GLib.DBusError, GLib.IOError;
}

public class TaskbarWindow : GLib.Object {
    public uint64 uid { get; construct; }
    public string app_id { get; set; default = ""; }
    public string wm_class { get; set; default = ""; }
    public string title { get; set; default = ""; }
    public bool has_focus { get; set; default = false; }
    public bool is_hidden { get; set; default = false; }
    public int workspace_index { get; set; default = 0; }
    public bool on_all_workspaces { get; set; default = false; }
    public string sandboxed_app_id { get; set; default = ""; }

    public TaskbarWindow (uint64 uid) {
        Object (uid: uid);
    }

    public bool update_properties (GLib.HashTable<string, Variant> properties) {
        bool changed = false;
        if ("app-id" in properties) {
            string val = properties["app-id"].get_string ();
            if (val != app_id) {
                app_id = val;
                changed = true;
            }
        }
        if ("wm-class" in properties) {
            string val = properties["wm-class"].get_string ();
            if (val != wm_class) {
                wm_class = val;
                changed = true;
            }
        }
        if ("sandboxed-app-id" in properties) {
            string val = properties["sandboxed-app-id"].get_string ();
            if (val != sandboxed_app_id) {
                sandboxed_app_id = val;
                changed = true;
            }
        }
        if ("title" in properties) {
            string val = properties["title"].get_string ();
            if (val != title) {
                title = val;
                changed = true;
            }
        }
        if ("has-focus" in properties) {
            bool val = properties["has-focus"].get_boolean ();
            if (val != has_focus) {
                has_focus = val;
                changed = true;
            }
        }
        if ("is-hidden" in properties) {
            bool val = properties["is-hidden"].get_boolean ();
            if (val != is_hidden) {
                is_hidden = val;
                changed = true;
            }
        }
        if ("workspace-index" in properties) {
            int val = properties["workspace-index"].get_int32 ();
            if (val != workspace_index) {
                workspace_index = val;
                changed = true;
            }
        }
        if ("on-all-workspaces" in properties) {
            bool val = properties["on-all-workspaces"].get_boolean ();
            if (val != on_all_workspaces) {
                on_all_workspaces = val;
                changed = true;
            }
        }
        return changed;
    }
}

public class GalaIntegration : GLib.Object {
    private static GalaIntegration? instance = null;

    public static GalaIntegration get_default () {
        if (instance == null) {
            instance = new GalaIntegration ();
        }
        return instance;
    }

    public GalaDesktopIntegration? desktop_integration { get; private set; default = null; }
    public GalaDBus? gala_dbus { get; private set; default = null; }
    public Gee.ArrayList<TaskbarWindow> windows { get; private set; }
    public int active_workspace_index { get; private set; default = 0; }
    public int n_workspaces { get; private set; default = 1; }

    public signal void windows_updated ();

    private GalaIntegration () {
        windows = new Gee.ArrayList<TaskbarWindow> ();
        init_dbus.begin ();
    }

    private uint sync_source_id = 0;
    private bool is_syncing = false;
    private bool sync_pending = false;

    public void queue_sync () {
        if (sync_source_id != 0) {
            return;
        }
        sync_source_id = GLib.Timeout.add (30, () => {
            sync_source_id = 0;
            if (!is_syncing) {
                sync_windows.begin ();
            } else {
                sync_pending = true;
            }
            return false;
        });
    }

    private async void init_dbus () {
        try {
            gala_dbus = yield Bus.get_proxy<GalaDBus> (
                BusType.SESSION,
                "org.pantheon.gala",
                "/org/pantheon/gala"
            );
        } catch (Error e) {
            warning ("Failed to connect to Gala DBus: %s", e.message);
        }

        try {
            desktop_integration = yield Bus.get_proxy<GalaDesktopIntegration> (
                BusType.SESSION,
                "org.pantheon.gala",
                "/org/pantheon/gala/DesktopInterface"
            );

            desktop_integration.windows_changed.connect (() => {
                queue_sync ();
            });

            desktop_integration.running_applications_changed.connect (() => {
                queue_sync ();
            });

            desktop_integration.active_workspace_changed.connect (() => {
                queue_sync ();
            });

            yield sync_windows ();
        } catch (Error e) {
            warning ("Failed to connect to Gala DesktopIntegration: %s", e.message);
        }
    }

    public async void sync_windows () {
        if (desktop_integration == null || is_syncing) {
            sync_pending = true;
            return;
        }

        is_syncing = true;
        try {
            int new_active_workspace = yield desktop_integration.get_active_workspace ();
            int new_n_workspaces = 1;
            try {
                new_n_workspaces = yield desktop_integration.get_n_workspaces ();
            } catch (Error e) {
                new_n_workspaces = 1;
            }
            var di_windows = yield desktop_integration.get_windows ();
            var new_windows = new Gee.ArrayList<TaskbarWindow> ();

            bool state_changed = false;
            if (new_active_workspace != active_workspace_index) {
                active_workspace_index = new_active_workspace;
                state_changed = true;
            }
            if (new_n_workspaces != n_workspaces) {
                n_workspaces = new_n_workspaces;
                state_changed = true;
            }
            if (di_windows.length != windows.size) {
                state_changed = true;
            }

            foreach (var di_window in di_windows) {
                var win = find_window (di_window.uid);
                if (win == null) {
                    win = new TaskbarWindow (di_window.uid);
                    win.update_properties (di_window.properties);
                    state_changed = true;
                } else {
                    if (win.update_properties (di_window.properties)) {
                        state_changed = true;
                    }
                }
                new_windows.add (win);
            }

            windows = new_windows;
            if (state_changed) {
                windows_updated ();
            }
        } catch (Error e) {
            warning ("sync_windows error: %s", e.message);
        } finally {
            is_syncing = false;
            if (sync_pending) {
                sync_pending = false;
                queue_sync ();
            }
        }
    }

    public TaskbarWindow? find_window (uint64 uid) {
        foreach (var win in windows) {
            if (win.uid == uid) {
                return win;
            }
        }
        return null;
    }

    public bool is_window_matching_app (TaskbarWindow win, string target_app_id) {
        if (win.app_id.has_prefix ("window:") && win.wm_class.length == 0) {
            return false;
        }

        var target_info = TaskbarItem.find_app_info (target_app_id);
        string canonical_target = (target_info != null) ? target_info.get_id () : target_app_id;
        string target_clean = canonical_target.has_suffix (".desktop") ? canonical_target.substring (0, canonical_target.length - 8) : canonical_target;

        // 1. Check window app_id
        if (win.app_id.length > 0 && !win.app_id.has_prefix ("window:")) {
            if (win.app_id.ascii_casecmp (canonical_target) == 0) return true;
            string win_app_clean = win.app_id.has_suffix (".desktop") ? win.app_id.substring (0, win.app_id.length - 8) : win.app_id;
            if (win_app_clean.ascii_casecmp (target_clean) == 0) return true;

            var win_app_info = TaskbarItem.find_app_info (win.app_id);
            if (win_app_info != null && target_info != null && win_app_info.get_id () == target_info.get_id ()) {
                return true;
            }
        }

        // 2. Check window wm_class
        if (win.wm_class.length > 0) {
            if (win.wm_class.ascii_casecmp (canonical_target) == 0 || win.wm_class.ascii_casecmp (target_clean) == 0) return true;

            if (target_info != null) {
                string? target_wmclass = target_info.get_startup_wm_class ();
                if (target_wmclass != null && target_wmclass.length > 0) {
                    if (win.wm_class.ascii_casecmp (target_wmclass) == 0) return true;
                }
            }

            var win_wm_info = TaskbarItem.find_app_info (win.wm_class);
            if (win_wm_info != null && target_info != null && win_wm_info.get_id () == target_info.get_id ()) {
                return true;
            }
        }

        // 3. Check window sandboxed_app_id
        if (win.sandboxed_app_id.length > 0) {
            if (win.sandboxed_app_id.ascii_casecmp (canonical_target) == 0 || win.sandboxed_app_id.ascii_casecmp (target_clean) == 0) return true;

            var win_sandbox_info = TaskbarItem.find_app_info (win.sandboxed_app_id);
            if (win_sandbox_info != null && target_info != null && win_sandbox_info.get_id () == target_info.get_id ()) {
                return true;
            }
        }

        return false;
    }

    public static bool is_auxiliary_or_pip_window (TaskbarWindow win) {
        if (win.title.length == 0) {
            return false;
        }
        string t = win.title.down ();
        if (t == "картинка в картинке" || t.has_prefix ("картинка в картинке") ||
            t == "picture-in-picture" || t.has_prefix ("picture-in-picture") ||
            t == "picture in picture" || t.has_prefix ("picture in picture") ||
            t == "картинка в картинці" || t.has_prefix ("картинка в картинці") ||
            t == "bild-in-bild" || t.has_prefix ("bild-in-bild") ||
            t == "incrustation vidéo" || t.has_prefix ("incrustation video") ||
            t == "imagen en imagen") {
            return true;
        }
        return false;
    }

    public Gee.ArrayList<TaskbarWindow> get_windows_for_app (string app_id) {
        var main_wins = new Gee.ArrayList<TaskbarWindow> ();
        var pip_wins = new Gee.ArrayList<TaskbarWindow> ();
        foreach (var win in windows) {
            if (win.workspace_index < 0 && !win.on_all_workspaces) {
                continue;
            }
            if (is_window_matching_app (win, app_id)) {
                if (is_auxiliary_or_pip_window (win)) {
                    pip_wins.add (win);
                } else {
                    main_wins.add (win);
                }
            }
        }
        if (main_wins.size > 0) {
            return main_wins;
        }
        return pip_wins;
    }

    public void focus_window (uint64 uid) {
        if (desktop_integration != null) {
            desktop_integration.focus_window.begin (uid);
        }
    }

    public void show_workspace_view () {
        if (gala_dbus != null) {
            gala_dbus.perform_action.begin (1); // ActionType.SHOW_WORKSPACE_VIEW = 1
        }
    }

    public void minimize_focused () {
        if (gala_dbus != null) {
            gala_dbus.perform_action.begin (3); // ActionType.HIDE_CURRENT = 3
        }
    }

    public void minimize_window (uint64 uid) {
        if (gala_dbus != null) {
            gala_dbus.perform_action.begin (3);
        } else if (desktop_integration != null) {
            desktop_integration.minimize_window.begin (uid);
        }
    }

    public void show_windows_for (string app_id) {
        if (desktop_integration != null) {
            string target_id = app_id;
            if (!target_id.has_suffix (".desktop")) {
                target_id = target_id + ".desktop";
            }
            desktop_integration.show_windows_for.begin (target_id);
        }
    }

    public void close_window (uint64 uid) {
        if (desktop_integration != null) {
            desktop_integration.close_window.begin (uid);
        }
    }

    public void move_window_to_workspace (uint64 uid, int32 index) {
        if (desktop_integration != null) {
            desktop_integration.move_window_to_workspace.begin (uid, index);
        }
    }

    public async void activate_or_insert_workspace_at (int target_ws) {
        if (desktop_integration == null) return;

        bool target_is_empty = (target_ws < n_workspaces && target_ws >= 0 && count_windows_on_workspace (target_ws) == 0);

        try {
            if (target_is_empty) {
                yield desktop_integration.activate_workspace (target_ws);
            } else {
                yield desktop_integration.insert_workspace (target_ws);
            }
        } catch (Error e) {
            warning ("activate_or_insert_workspace_at error: %s", e.message);
        }

        yield sync_windows ();
    }

    public async void insert_workspace (int32 index) {
        if (desktop_integration != null) {
            try {
                yield desktop_integration.insert_workspace (index);
            } catch (Error e) {
                warning ("insert_workspace error: %s", e.message);
            }
        }
        yield sync_windows ();
    }

    public async void activate_workspace_async (int32 index) {
        if (desktop_integration != null) {
            try {
                yield desktop_integration.activate_workspace (index);
            } catch (Error e) {
                warning ("activate_workspace error: %s", e.message);
            }
        }
        yield sync_windows ();
    }

    public void activate_workspace (int32 index) {
        activate_workspace_async.begin (index);
    }

    public void reorder_workspace (int32 index, int32 new_index) {
        if (desktop_integration != null) {
            desktop_integration.reorder_workspace.begin (index, new_index);
        }
    }

    public int count_windows_on_workspace (int ws_index) {
        int count = 0;
        foreach (var win in windows) {
            if (win.workspace_index == ws_index && !win.on_all_workspaces && !is_auxiliary_or_pip_window (win)) {
                count++;
            }
        }
        return count;
    }

    public int find_empty_workspace () {
        for (int i = 0; i < n_workspaces; i++) {
            if (count_windows_on_workspace (i) == 0) {
                return i;
            }
        }
        return -1;
    }

    public async void move_window_to_new_workspace_at (uint64 uid, int source_ws, int target_insert_idx) {
        // If this window is the sole window on its workspace, and the user drops it
        // on the separator immediately before (target_insert_idx == source_ws)
        // or immediately after (target_insert_idx == source_ws + 1),
        // it stays exactly where it was ("возвращаем назад").
        if (source_ws >= 0 && count_windows_on_workspace (source_ws) <= 1) {
            if (target_insert_idx == source_ws || target_insert_idx == source_ws + 1) {
                activate_workspace (source_ws);
                queue_sync ();
                return;
            }
        }

        try {
            if (desktop_integration != null) {
                yield desktop_integration.insert_workspace (target_insert_idx);
                yield desktop_integration.move_window_to_workspace (uid, target_insert_idx);
                yield desktop_integration.activate_workspace (target_insert_idx);
            }
        } catch (Error e) {
            warning ("move_window_to_new_workspace_at error: %s", e.message);
        }

        queue_sync ();
    }

    public Gee.ArrayList<TaskbarWindow> get_windows_for_app_on_workspace (string app_id, int ws_index) {
        var main_wins = new Gee.ArrayList<TaskbarWindow> ();
        var pip_wins = new Gee.ArrayList<TaskbarWindow> ();
        foreach (var win in windows) {
            if ((win.workspace_index == ws_index || win.on_all_workspaces) && is_window_matching_app (win, app_id)) {
                if (is_auxiliary_or_pip_window (win)) {
                    pip_wins.add (win);
                } else {
                    main_wins.add (win);
                }
            }
        }
        if (main_wins.size > 0) {
            return main_wins;
        }
        return pip_wins;
    }
}

}
