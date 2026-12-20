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

[DBus (name = "org.pantheon.gala.WingpanelInterface")]
public class WingpanelInterface.DBusServer : Object {
    private BackgroundManager background_manager;
    private FocusManager focus_manager;

    public signal void state_changed (BackgroundState state, uint animation_duration);
    public signal void compact_changed (bool is_compact);
    public signal void panel_overlap_changed (bool is_overlapping);

    public void initialize (int panel_height) throws GLib.Error {
        background_manager = new BackgroundManager (panel_height);
        background_manager.state_changed.connect ((state, animation_duration) => {
            state_changed (state, animation_duration);
        });
        background_manager.compact_changed.connect ((compact) => {
            compact_changed (compact);
        });
        background_manager.panel_overlap_changed.connect ((overlapping) => {
            panel_overlap_changed (overlapping);
        });

        focus_manager = new FocusManager ();
    }

    public bool get_is_compact () throws GLib.Error {
        return background_manager.is_compact;
    }

    public bool get_is_panel_overlapping () throws GLib.Error {
        return background_manager.is_panel_overlapping;
    }

    public bool begin_grab_focused_window (int x, int y) throws GLib.Error {
        return focus_manager.begin_grab_focused_window (x, y);
    }

    public void remember_focused_window () throws GLib.Error {
        focus_manager.remember_focused_window ();
    }

    public void restore_focused_window () throws GLib.Error {
        focus_manager.restore_focused_window ();
    }
}
