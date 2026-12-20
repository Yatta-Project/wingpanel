/*
 * Copyright (c) 2011-2015 Ikey Doherty <ikey@solus-project.com>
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

public class Wingpanel.Services.PopoverManager : Object {
    private unowned Wingpanel.PanelWindow? owner;

    private Gtk.GestureMultiPress owner_gesture_controller;

    private Gee.HashMap<string, Wingpanel.Widgets.IndicatorEntry> registered_indicators;
    private Wingpanel.Widgets.IndicatorPopover popover;
    private Wingpanel.Widgets.IndicatorEntry? _current_indicator = null;
    public Wingpanel.Widgets.IndicatorEntry? current_indicator {
        get {
            return _current_indicator;
        }

        set {
            if (value == null && _current_indicator == null) {
                return;
            }

            if (_current_indicator == null && value != null) { // First open
                _current_indicator = value;
            } else if (value == null && _current_indicator != null) { // Close requested
                _current_indicator.base_indicator.closed ();
                _current_indicator = null;
            } else if (_current_indicator.base_indicator.code_name == value.base_indicator.code_name) { // Close due to toggle
                _current_indicator.base_indicator.closed ();
                _current_indicator = null;
            } else { // Switch
                update_has_tooltip (_current_indicator.display_widget);
                _current_indicator.base_indicator.closed ();
                _current_indicator = value;
            }

            if (_current_indicator != null) {
                popover.set_content (_current_indicator.indicator_widget);
                popover.relative_to = _current_indicator;
                if (owner != null) {
                    popover.monitor_width = owner.get_monitor_width ();
                    var avatar = owner.get_avatar_widget ();
                    if (_current_indicator.display_widget is Widgets.AvatarWidget) {
                        popover.max_end_margin = 12;
                    } else if (avatar != null && avatar.get_visible ()) {
                        popover.max_end_margin = avatar.is_compact ? 45 : 82;
                    } else {
                        popover.max_end_margin = 0;
                    }
                }
                update_pointing_rect ();
                update_has_tooltip (_current_indicator.display_widget, false);
                owner.set_expanded (true);
                owner.present ();
                popover.popup ();
                popover.show_all ();
                _current_indicator.base_indicator.opened ();
            } else {
                if (popover.get_relative_to () is Wingpanel.Widgets.IndicatorEntry) {
                    update_has_tooltip (((Wingpanel.Widgets.IndicatorEntry)popover.get_relative_to ()).display_widget);
                }
                popover.popdown ();
                if (!popover.get_mapped () && owner != null) {
                    owner.set_expanded (false);
                }
            }
        }
    }

    public PopoverManager (Wingpanel.PanelWindow? owner) {
        registered_indicators = new Gee.HashMap<string, Wingpanel.Widgets.IndicatorEntry> ();

        this.owner = owner;

        popover = new Wingpanel.Widgets.IndicatorPopover ();

        popover.closed.connect (() => {
            current_indicator = null;
        });

        popover.unmap.connect (() => {
            if (_current_indicator == null && owner != null) {
                owner.set_expanded (false);
            }
        });

        owner_gesture_controller = new Gtk.GestureMultiPress (owner) {
            window = owner.get_window ()
        };
        owner_gesture_controller.pressed.connect (() => current_indicator = null);

        //Replace with EventController propagation limit SAME_NATIVE in GTK 4
        owner.realize.connect (() => owner_gesture_controller.window = owner.get_window ());
    }

    public void set_popover_visible (string code_name, bool visible) {
        if (registered_indicators.has_key (code_name)) {
            var new_indicator = registered_indicators.get (code_name);

            if (visible && (current_indicator == null || current_indicator.base_indicator.code_name != new_indicator.base_indicator.code_name)) {
                current_indicator = new_indicator;
            } else if (current_indicator.base_indicator.code_name == new_indicator.base_indicator.code_name && !visible) {
                current_indicator = null;
            }
        }
    }

    public void toggle_popover_visible (string code_name) {
        if (registered_indicators.has_key (code_name)) {
            current_indicator = registered_indicators.get (code_name);
        }
    }

    public bool get_visible (Wingpanel.Widgets.IndicatorEntry entry) {
        return current_indicator != null && current_indicator.base_indicator.code_name == entry.base_indicator.code_name;
    }

    private void update_has_tooltip (Gtk.Widget display_widget, bool enable = true) {
        if (display_widget != null) {
            display_widget.has_tooltip = enable;
            if (display_widget is Gtk.Container) {
                ((Gtk.Container) display_widget).forall ((child) => {
                    update_has_tooltip (child, enable);
                });
            }
        }
    }

    public void close () {
        if (current_indicator != null) {
            current_indicator = null;
        }
    }

    public void clamp_popover () {
        if (_current_indicator != null) {
            popover.clamp_to_safe_bounds (popover.get_allocated_width ());
        }
    }

    public void update_pointing_rect () {
        if (_current_indicator != null) {
            if (owner != null) {
                popover.monitor_width = owner.get_monitor_width ();
                var avatar = owner.get_avatar_widget ();
                if (_current_indicator.display_widget is Widgets.AvatarWidget) {
                    popover.max_end_margin = 12;
                } else if (avatar != null && avatar.get_visible ()) {
                    popover.max_end_margin = avatar.is_compact ? 45 : 82;
                } else {
                    popover.max_end_margin = 0;
                }
            }
            Gdk.Rectangle pointing_rect;
            if (_current_indicator.get_custom_pointing_rect (out pointing_rect)) {
                popover.set_pointing_to (pointing_rect);
            } else {
                int w = _current_indicator.get_allocated_width ();
                int h = _current_indicator.get_allocated_height ();
                if (w > 0 && h > 0) {
                    Gdk.Rectangle default_rect = { 0, 0, w, h };
                    popover.set_pointing_to (default_rect);
                }
            }
            popover.clamp_to_safe_bounds (popover.get_allocated_width ());
        }
    }

    public void unregister_indicator (Wingpanel.Widgets.IndicatorEntry? widg) {
        if (registered_indicators.has_key (widg.base_indicator.code_name)) {
            registered_indicators.unset (widg.base_indicator.code_name);
        }
    }

    public void register_indicator (Wingpanel.Widgets.IndicatorEntry? widg) {
        if (registered_indicators.has_key (widg.base_indicator.code_name)) {
            return;
        }

        registered_indicators.set (widg.base_indicator.code_name, widg);

        if (widg.display_widget is Widgets.AvatarWidget) {
            ((Widgets.AvatarWidget) widg.display_widget).pointing_rect_changed.connect (() => {
                if (_current_indicator == widg) {
                    update_pointing_rect ();
                }
            });
        }
    }
}
