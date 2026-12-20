/*
 * SPDX-License-Identifier: GPL-3.0-or-later
 * TrayDbusServices: StatusNotifierWatcher (SNI) + Unity.LauncherEntry + DBusMenu support
 */

namespace Wingpanel.Widgets {

public class SniMenuItemData : GLib.Object {
    public int32 id { get; set; }
    public string label { get; set; default = ""; }
    public bool enabled { get; set; default = true; }
    public bool is_separator { get; set; default = false; }
}

public class SniItemInfo : GLib.Object {
    public string service_key { get; construct; }
    public string dest { get; set; default = ""; }
    public string path { get; set; default = "/StatusNotifierItem"; }
    public string sender { get; set; default = ""; }
    public string sni_id { get; set; default = ""; }
    public string title { get; set; default = ""; }
    public string category { get; set; default = "ApplicationStatus"; }
    public string status { get; set; default = "Active"; }
    public string icon_name { get; set; default = ""; }
    public string tooltip_text { get; set; default = ""; }
    public string menu_path { get; set; default = ""; }
    public string canonical_app_id { get; set; default = ""; }
    public uint signal_sub_id { get; set; default = 0; }
    public uint watch_id { get; set; default = 0; }

    public SniItemInfo (string service_key) {
        Object (service_key: service_key);
    }

    public bool is_system_service () {
        return category == "SystemServices" || sni_id == "nm-applet";
    }

    public bool is_attention () {
        return status == "NeedsAttention" || icon_name.contains ("attention");
    }

    public void activate (int x = 0, int y = 0) {
        try {
            var bus = GLib.Bus.get_sync (GLib.BusType.SESSION);
            bus.call.begin (
                dest, path, "org.kde.StatusNotifierItem", "Activate",
                new GLib.Variant ("(ii)", x, y), null, GLib.DBusCallFlags.NONE, 1000, null
            );
        } catch (Error e) {}
    }

    public void secondary_activate (int x = 0, int y = 0) {
        try {
            var bus = GLib.Bus.get_sync (GLib.BusType.SESSION);
            bus.call.begin (
                dest, path, "org.kde.StatusNotifierItem", "SecondaryActivate",
                new GLib.Variant ("(ii)", x, y), null, GLib.DBusCallFlags.NONE, 1000, null
            );
        } catch (Error e) {}
    }

    public Gee.ArrayList<SniMenuItemData> get_menu_items_sync () {
        var list = new Gee.ArrayList<SniMenuItemData> ();
        if (menu_path.length == 0) return list;
        try {
            var bus = GLib.Bus.get_sync (GLib.BusType.SESSION);
            string[] props = { "label", "enabled", "visible", "type" };
            var res = bus.call_sync (
                dest, menu_path, "com.canonical.dbusmenu", "GetLayout",
                new GLib.Variant ("(ii^as)", 0, 1, props),
                new GLib.VariantType ("(u(ia{sv}av))"),
                GLib.DBusCallFlags.NONE, 300, null
            );
            GLib.Variant root_layout;
            res.get ("(u@(ia{sv}av))", null, out root_layout);
            var children_var = root_layout.get_child_value (2);
            size_t n = children_var.n_children ();
            for (size_t i = 0; i < n; i++) {
                var child = children_var.get_child_value (i);
                var inner = child.get_variant ();
                int32 cid = inner.get_child_value (0).get_int32 ();
                var cprops = inner.get_child_value (1);

                bool visible = true;
                var vis_v = cprops.lookup_value ("visible", GLib.VariantType.BOOLEAN);
                if (vis_v != null) visible = vis_v.get_boolean ();
                if (!visible) continue;

                string mtype = "";
                var type_v = cprops.lookup_value ("type", GLib.VariantType.STRING);
                if (type_v != null) mtype = type_v.get_string ();

                string lbl = "";
                var lbl_v = cprops.lookup_value ("label", GLib.VariantType.STRING);
                if (lbl_v != null) lbl = lbl_v.get_string ().replace ("_", "");

                bool enabled = true;
                var en_v = cprops.lookup_value ("enabled", GLib.VariantType.BOOLEAN);
                if (en_v != null) enabled = en_v.get_boolean ();

                if (mtype == "separator") {
                    var sep = new SniMenuItemData ();
                    sep.id = cid;
                    sep.is_separator = true;
                    list.add (sep);
                } else if (lbl.length > 0) {
                    var mi = new SniMenuItemData ();
                    mi.id = cid;
                    mi.label = lbl;
                    mi.enabled = enabled;
                    list.add (mi);
                }
            }
        } catch (Error e) {}
        return list;
    }

    public void activate_menu_item (int32 id) {
        if (menu_path.length == 0) return;
        try {
            var bus = GLib.Bus.get_sync (GLib.BusType.SESSION);
            uint32 ts = (uint32) (GLib.get_real_time () / 1000000);
            bus.call.begin (
                dest, menu_path, "com.canonical.dbusmenu", "Event",
                new GLib.Variant ("(isvu)", id, "clicked", new GLib.Variant.string (""), ts),
                null, GLib.DBusCallFlags.NONE, 500, null
            );
        } catch (Error e) {}
    }
}

public class LauncherBadgeInfo : GLib.Object {
    public int64 count { get; set; default = 0; }
    public bool count_visible { get; set; default = false; }
    public double progress { get; set; default = 0.0; }
    public bool progress_visible { get; set; default = false; }
    public bool urgent { get; set; default = false; }
}

public class MprisPlayerInfo : GLib.Object {
    public string bus_name { get; construct; }
    public string desktop_entry { get; set; default = ""; }
    public string identity { get; set; default = ""; }
    public string canonical_app_id { get; set; default = ""; }
    public bool is_playing { get; set; default = false; }
    public uint prop_sub_id { get; set; default = 0; }

    public MprisPlayerInfo (string bus_name) {
        Object (bus_name: bus_name);
    }
}

[DBus (name = "org.kde.StatusNotifierWatcher")]
public class StatusNotifierWatcherService : GLib.Object {
    private unowned TrayDbusServices owner;

    public bool is_status_notifier_host_registered { get { return true; } }
    public int protocol_version { get { return 0; } }
    public string[] registered_status_notifier_items {
        owned get { return owner.get_registered_keys (); }
    }

    public signal void status_notifier_item_registered (string service);
    public signal void status_notifier_item_unregistered (string service);
    public signal void status_notifier_host_registered ();

    public StatusNotifierWatcherService (TrayDbusServices owner) {
        this.owner = owner;
    }

    public void register_status_notifier_item (string service, GLib.BusName sender) throws GLib.Error {
        owner.register_sni_item ((string) sender, service);
    }

    public void register_status_notifier_host (string service) throws GLib.Error {
    }
}

public class TrayDbusServices : GLib.Object {
    private static TrayDbusServices? instance = null;

    public static TrayDbusServices get_default () {
        if (instance == null) {
            instance = new TrayDbusServices ();
        }
        return instance;
    }

    public signal void changed ();
    public signal void mpris_changed ();

    private GLib.DBusConnection? session_bus = null;
    private uint own_watcher_id = 0;
    private uint reg_obj_id = 0;
    private uint launcher_sub_id = 0;
    private uint mpris_name_sub_id = 0;
    private StatusNotifierWatcherService? watcher_service = null;
    private Gee.HashMap<string, SniItemInfo> sni_items = new Gee.HashMap<string, SniItemInfo> ();
    private Gee.HashMap<string, LauncherBadgeInfo> badges = new Gee.HashMap<string, LauncherBadgeInfo> ();
    private Gee.HashMap<string, MprisPlayerInfo> mpris_players = new Gee.HashMap<string, MprisPlayerInfo> ();

    private TrayDbusServices () {
        init_dbus ();
    }

    public string[] get_registered_keys () {
        string[] arr = {};
        foreach (var k in sni_items.keys) {
            arr += k;
        }
        return arr;
    }

    private void init_dbus () {
        try {
            session_bus = GLib.Bus.get_sync (GLib.BusType.SESSION);
        } catch (Error e) {
            return;
        }

        // 1. Subscribe to com.canonical.Unity.LauncherEntry Update signals
        launcher_sub_id = session_bus.signal_subscribe (
            null,
            "com.canonical.Unity.LauncherEntry",
            "Update",
            null,
            null,
            GLib.DBusSignalFlags.NONE,
            (conn, sender, obj_path, iface_name, sig_name, parameters) => {
                if (parameters == null || parameters.n_children () < 2) return;
                string app_uri = parameters.get_child_value (0).get_string ();
                var props = parameters.get_child_value (1);

                string norm_id = normalize_app_id (app_uri);
                if (norm_id.length == 0) return;

                var badge = badges.has_key (norm_id) ? badges[norm_id] : new LauncherBadgeInfo ();
                var cv = props.lookup_value ("count-visible", GLib.VariantType.BOOLEAN);
                if (cv != null) badge.count_visible = cv.get_boolean ();
                var cnt = props.lookup_value ("count", GLib.VariantType.INT64);
                if (cnt != null) badge.count = cnt.get_int64 ();
                var pv = props.lookup_value ("progress-visible", GLib.VariantType.BOOLEAN);
                if (pv != null) badge.progress_visible = pv.get_boolean ();
                var pr = props.lookup_value ("progress", GLib.VariantType.DOUBLE);
                if (pr != null) badge.progress = pr.get_double ();
                var ur = props.lookup_value ("urgent", GLib.VariantType.BOOLEAN);
                if (ur != null) badge.urgent = ur.get_boolean ();

                badges[norm_id] = badge;
                GLib.Idle.add (() => {
                    changed ();
                    return GLib.Source.REMOVE;
                });
            }
        );

        // 2. Own org.kde.StatusNotifierWatcher
        try {
            watcher_service = new StatusNotifierWatcherService (this);
            own_watcher_id = GLib.Bus.own_name_on_connection (
                session_bus,
                "org.kde.StatusNotifierWatcher",
                GLib.BusNameOwnerFlags.NONE,
                (conn, name) => {
                    try {
                        reg_obj_id = conn.register_object ("/StatusNotifierWatcher", watcher_service);
                    } catch (Error e) {}
                },
                null
            );
        } catch (Error e) {}

        // 3. Track MPRIS2 media players (org.mpris.MediaPlayer2.*)
        init_mpris_tracking ();
    }

    public void register_sni_item (string sender, string service) {
        if (session_bus == null || service.length == 0) return;

        string dest = service.has_prefix ("/") ? sender : service;
        string path = service.has_prefix ("/") ? service : "/StatusNotifierItem";
        string key = "%s%s".printf (dest, path);

        if (sni_items.has_key (key)) {
            refresh_sni_properties.begin (sni_items[key]);
            return;
        }

        var item = new SniItemInfo (key);
        item.dest = dest;
        item.path = path;
        item.sender = sender;
        sni_items[key] = item;

        item.watch_id = GLib.Bus.watch_name_on_connection (
            session_bus,
            dest,
            GLib.BusNameWatcherFlags.NONE,
            null,
            (conn, name) => {
                unregister_sni_item (key);
            }
        );

        item.signal_sub_id = session_bus.signal_subscribe (
            dest,
            "org.kde.StatusNotifierItem",
            null,
            path,
            null,
            GLib.DBusSignalFlags.NONE,
            (conn, s, p, iface, sig, parms) => {
                if (sig == "NewStatus" || sig == "NewIcon" || sig == "NewAttentionIcon" || sig == "NewToolTip") {
                    refresh_sni_properties.begin (item);
                }
            }
        );

        refresh_sni_properties.begin (item);
        try {
            session_bus.emit_signal (
                null, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                "StatusNotifierItemRegistered", new GLib.Variant ("(s)", key)
            );
        } catch (Error e) {}
    }

    private void unregister_sni_item (string key) {
        if (!sni_items.has_key (key)) return;
        var item = sni_items[key];
        if (item.signal_sub_id != 0 && session_bus != null) {
            session_bus.signal_unsubscribe (item.signal_sub_id);
        }
        if (item.watch_id != 0) {
            GLib.Bus.unwatch_name (item.watch_id);
        }
        sni_items.unset (key);
        try {
            if (session_bus != null) {
                session_bus.emit_signal (
                    null, "/StatusNotifierWatcher", "org.kde.StatusNotifierWatcher",
                    "StatusNotifierItemUnregistered", new GLib.Variant ("(s)", key)
                );
            }
        } catch (Error e) {}
        changed ();
    }

    private async void refresh_sni_properties (SniItemInfo item) {
        if (session_bus == null) return;
        foreach (string iface in new string[] { "org.kde.StatusNotifierItem", "org.ayatana.NotificationItem" }) {
            try {
                var res = yield session_bus.call (
                    item.dest, item.path, "org.freedesktop.DBus.Properties", "GetAll",
                    new GLib.Variant ("(s)", iface),
                    new GLib.VariantType ("(a{sv})"),
                    GLib.DBusCallFlags.NONE, 1000, null
                );
                var props = res.get_child_value (0);

                var id_v = props.lookup_value ("Id", GLib.VariantType.STRING);
                if (id_v != null) item.sni_id = id_v.get_string ();

                var title_v = props.lookup_value ("Title", GLib.VariantType.STRING);
                if (title_v != null) item.title = title_v.get_string ();

                var cat_v = props.lookup_value ("Category", GLib.VariantType.STRING);
                if (cat_v != null) item.category = cat_v.get_string ();

                var st_v = props.lookup_value ("Status", GLib.VariantType.STRING);
                if (st_v != null) item.status = st_v.get_string ();

                var icon_v = props.lookup_value ("IconName", GLib.VariantType.STRING);
                if (icon_v != null) item.icon_name = icon_v.get_string ();

                var menu_v = props.lookup_value ("Menu", GLib.VariantType.OBJECT_PATH);
                if (menu_v != null) item.menu_path = menu_v.get_string ();

                var tt_v = props.lookup_value ("ToolTip", new GLib.VariantType ("(sa(iiay)ss)"));
                if (tt_v != null) {
                    string tt_title = tt_v.get_child_value (2).get_string ();
                    string tt_desc = tt_v.get_child_value (3).get_string ();
                    if (tt_desc.length > 0 && tt_title.length > 0) {
                        item.tooltip_text = "%s — %s".printf (tt_title, tt_desc);
                    } else if (tt_title.length > 0) {
                        item.tooltip_text = tt_title;
                    } else if (tt_desc.length > 0) {
                        item.tooltip_text = tt_desc;
                    }
                }

                item.canonical_app_id = resolve_canonical_id (item);
                changed ();
                return;
            } catch (Error e) {
                // Try next interface
            }
        }
    }

    private static string resolve_canonical_id (SniItemInfo item) {
        string[] candidates = { item.sni_id, item.title, item.icon_name };
        foreach (var cand in candidates) {
            if (cand.length == 0) continue;
            var info = TaskbarItem.find_app_info (cand);
            if (info != null) return info.get_id ();
            // Try stripping -attention-symbolic or -symbolic suffixes
            string clean = cand;
            if (clean.has_suffix ("-attention-symbolic")) {
                clean = clean.substring (0, clean.length - "-attention-symbolic".length);
            } else if (clean.has_suffix ("-symbolic")) {
                clean = clean.substring (0, clean.length - "-symbolic".length);
            }
            if (clean != cand) {
                info = TaskbarItem.find_app_info (clean);
                if (info != null) return info.get_id ();
            }
        }
        return item.sni_id.length > 0 ? item.sni_id : item.service_key;
    }

    private static string normalize_app_id (string raw) {
        string s = raw;
        if (s.has_prefix ("application://")) {
            s = s.substring ("application://".length);
        }
        var info = TaskbarItem.find_app_info (s);
        return (info != null) ? info.get_id () : s;
    }

    public SniItemInfo? find_sni_for_app (string app_id) {
        string norm = normalize_app_id (app_id);
        string base_id = norm.has_suffix (".desktop") ? norm.substring (0, norm.length - 8) : norm;
        string raw_base = app_id.has_suffix (".desktop") ? app_id.substring (0, app_id.length - 8) : app_id;
        foreach (var item in sni_items.values) {
            if (item.is_system_service ()) continue;
            string item_base = item.canonical_app_id.has_suffix (".desktop")
                ? item.canonical_app_id.substring (0, item.canonical_app_id.length - 8)
                : item.canonical_app_id;
            if (item.canonical_app_id == norm || item.canonical_app_id == app_id ||
                item_base.ascii_casecmp (base_id) == 0 ||
                item.sni_id.ascii_casecmp (app_id) == 0 ||
                item.sni_id.ascii_casecmp (raw_base) == 0 ||
                item.sni_id.ascii_casecmp (base_id) == 0) {
                return item;
            }
        }
        return null;
    }

    public Gee.ArrayList<SniItemInfo> get_active_app_sni_items () {
        var list = new Gee.ArrayList<SniItemInfo> ();
        foreach (var item in sni_items.values) {
            if (item.is_system_service ()) continue;
            list.add (item);
        }
        return list;
    }

    public LauncherBadgeInfo? get_badge_for_app (string app_id) {
        string norm = normalize_app_id (app_id);
        if (badges.has_key (norm)) return badges[norm];
        if (badges.has_key (app_id)) return badges[app_id];
        string base_norm = norm.has_suffix (".desktop") ? norm.substring (0, norm.length - 8) : norm;
        foreach (var entry in badges.entries) {
            string k_base = entry.key.has_suffix (".desktop")
                ? entry.key.substring (0, entry.key.length - 8)
                : entry.key;
            if (k_base.ascii_casecmp (base_norm) == 0 || k_base.ascii_casecmp (app_id) == 0) {
                return entry.value;
            }
        }
        return null;
    }

    private void init_mpris_tracking () {
        if (session_bus == null) return;

        mpris_name_sub_id = session_bus.signal_subscribe (
            "org.freedesktop.DBus",
            "org.freedesktop.DBus",
            "NameOwnerChanged",
            "/org/freedesktop/DBus",
            null,
            GLib.DBusSignalFlags.NONE,
            (conn, sender, obj_path, iface_name, sig_name, parameters) => {
                if (parameters == null || parameters.n_children () < 3) return;
                string name = parameters.get_child_value (0).get_string ();
                if (!name.has_prefix ("org.mpris.MediaPlayer2.")) return;
                string new_owner = parameters.get_child_value (2).get_string ();
                if (new_owner.length > 0) {
                    add_mpris_player (name);
                } else {
                    remove_mpris_player (name);
                }
            }
        );

        list_initial_mpris_players.begin ();
    }

    private async void list_initial_mpris_players () {
        if (session_bus == null) return;
        try {
            var res = yield session_bus.call (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "ListNames",
                null,
                new GLib.VariantType ("(as)"),
                GLib.DBusCallFlags.NONE,
                1000,
                null
            );
            var arr = res.get_child_value (0);
            size_t n = arr.n_children ();
            for (size_t i = 0; i < n; i++) {
                string name = arr.get_child_value (i).get_string ();
                if (name.has_prefix ("org.mpris.MediaPlayer2.")) {
                    add_mpris_player (name);
                }
            }
        } catch (Error e) {}
    }

    private void add_mpris_player (string bus_name) {
        if (session_bus == null || mpris_players.has_key (bus_name)) return;
        var player = new MprisPlayerInfo (bus_name);
        mpris_players[bus_name] = player;

        player.prop_sub_id = session_bus.signal_subscribe (
            bus_name,
            "org.freedesktop.DBus.Properties",
            "PropertiesChanged",
            "/org/mpris/MediaPlayer2",
            "org.mpris.MediaPlayer2.Player",
            GLib.DBusSignalFlags.NONE,
            (conn, sender, obj_path, iface_name, sig_name, parameters) => {
                if (parameters == null || parameters.n_children () < 2) return;
                var changed_props = parameters.get_child_value (1);
                var status_v = changed_props.lookup_value ("PlaybackStatus", GLib.VariantType.STRING);
                if (status_v != null) {
                    bool playing = (status_v.get_string () == "Playing");
                    if (player.is_playing != playing) {
                        player.is_playing = playing;
                        GLib.Idle.add (() => {
                            mpris_changed ();
                            return GLib.Source.REMOVE;
                        });
                    }
                }
            }
        );

        refresh_mpris_player.begin (player);
    }

    private void remove_mpris_player (string bus_name) {
        if (!mpris_players.has_key (bus_name)) return;
        var player = mpris_players[bus_name];
        bool was_playing = player.is_playing;
        if (player.prop_sub_id != 0 && session_bus != null) {
            session_bus.signal_unsubscribe (player.prop_sub_id);
        }
        mpris_players.unset (bus_name);
        if (was_playing) {
            GLib.Idle.add (() => {
                mpris_changed ();
                return GLib.Source.REMOVE;
            });
        }
    }

    private async void refresh_mpris_player (MprisPlayerInfo player) {
        if (session_bus == null) return;
        try {
            var root_res = yield session_bus.call (
                player.bus_name,
                "/org/mpris/MediaPlayer2",
                "org.freedesktop.DBus.Properties",
                "GetAll",
                new GLib.Variant ("(s)", "org.mpris.MediaPlayer2"),
                new GLib.VariantType ("(a{sv})"),
                GLib.DBusCallFlags.NONE,
                800,
                null
            );
            var rprops = root_res.get_child_value (0);
            var de_v = rprops.lookup_value ("DesktopEntry", GLib.VariantType.STRING);
            if (de_v != null) player.desktop_entry = de_v.get_string ();
            var id_v = rprops.lookup_value ("Identity", GLib.VariantType.STRING);
            if (id_v != null) player.identity = id_v.get_string ();
        } catch (Error e) {}

        player.canonical_app_id = resolve_mpris_canonical_id (player);

        try {
            var p_res = yield session_bus.call (
                player.bus_name,
                "/org/mpris/MediaPlayer2",
                "org.freedesktop.DBus.Properties",
                "Get",
                new GLib.Variant ("(ss)", "org.mpris.MediaPlayer2.Player", "PlaybackStatus"),
                new GLib.VariantType ("(v)"),
                GLib.DBusCallFlags.NONE,
                800,
                null
            );
            var v = p_res.get_child_value (0).get_variant ();
            if (v.is_of_type (GLib.VariantType.STRING)) {
                player.is_playing = (v.get_string () == "Playing");
            }
        } catch (Error e) {}

        GLib.Idle.add (() => {
            mpris_changed ();
            return GLib.Source.REMOVE;
        });
    }

    private static string resolve_mpris_canonical_id (MprisPlayerInfo p) {
        string short_bus = p.bus_name.has_prefix ("org.mpris.MediaPlayer2.")
            ? p.bus_name.substring ("org.mpris.MediaPlayer2.".length)
            : p.bus_name;
        int inst_idx = short_bus.index_of (".instance");
        if (inst_idx > 0) {
            short_bus = short_bus.substring (0, inst_idx);
        }
        string[] candidates = { p.desktop_entry, p.identity, short_bus };
        foreach (var cand in candidates) {
            if (cand.length == 0) continue;
            var info = TaskbarItem.find_app_info (cand);
            if (info != null) return info.get_id ();
        }
        return p.desktop_entry.length > 0 ? p.desktop_entry : short_bus;
    }

    public bool is_app_playing_media (string app_id) {
        if (app_id.length == 0 || mpris_players.size == 0) return false;
        string norm = normalize_app_id (app_id);
        string base_id = norm.has_suffix (".desktop") ? norm.substring (0, norm.length - 8) : norm;
        string raw_base = app_id.has_suffix (".desktop") ? app_id.substring (0, app_id.length - 8) : app_id;

        foreach (var p in mpris_players.values) {
            if (!p.is_playing) continue;
            string p_base = p.canonical_app_id.has_suffix (".desktop")
                ? p.canonical_app_id.substring (0, p.canonical_app_id.length - 8)
                : p.canonical_app_id;
            if (p.canonical_app_id == norm || p.canonical_app_id == app_id ||
                p_base.ascii_casecmp (base_id) == 0 ||
                (p.desktop_entry.length > 0 && (p.desktop_entry.ascii_casecmp (base_id) == 0 || p.desktop_entry.ascii_casecmp (raw_base) == 0))) {
                return true;
            }
        }
        return false;
    }
}

}
