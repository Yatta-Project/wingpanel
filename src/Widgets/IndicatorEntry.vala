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

public class Wingpanel.Widgets.IndicatorEntry : Gtk.EventBox {
    public Indicator base_indicator { get; construct; }
    public Services.PopoverManager popover_manager { get; construct; }

    public IndicatorBar? indicator_bar;
    public Gtk.Widget display_widget { get; private set; }

    private Gtk.Widget _indicator_widget = null;
    public unowned Gtk.Widget indicator_widget {
        get {
            if (_indicator_widget == null) {
                _indicator_widget = base_indicator.get_widget ();
            }

            return _indicator_widget;
        }
    }

    private Gtk.Revealer revealer;

    private Gtk.GestureMultiPress gesture_controller;
    private Gtk.EventControllerMotion motion_controller;

    public bool get_custom_pointing_rect (out Gdk.Rectangle rect) {
        if (display_widget is AvatarWidget) {
            var raw_rect = ((AvatarWidget) display_widget).get_avatar_pointing_rect ();
            int dest_x = raw_rect.x;
            int dest_y = raw_rect.y;
            if (display_widget.get_realized () && get_realized ()) {
                display_widget.translate_coordinates (this, raw_rect.x, raw_rect.y, out dest_x, out dest_y);
            }
            rect = Gdk.Rectangle () {
                x = dest_x,
                y = dest_y,
                width = raw_rect.width,
                height = raw_rect.height
            };
            return true;
        }
        rect = Gdk.Rectangle ();
        return false;
    }

    public IndicatorEntry (Indicator base_indicator, Services.PopoverManager popover_manager) {
        Object (
            base_indicator: base_indicator,
            popover_manager: popover_manager
        );
    }

    construct {
        can_focus = false;
        display_widget = base_indicator.get_display_widget ();
        halign = Gtk.Align.START;
        valign = Gtk.Align.CENTER;
        set_size_request (-1, 28);
        name = base_indicator.code_name + "/entry";

        if (display_widget == null) {
            return;
        }

        revealer = new Gtk.Revealer () {
            child = display_widget,
            valign = Gtk.Align.CENTER
        };
        if (base_indicator.code_name != Indicator.SESSION) {
            revealer.get_style_context ().add_class ("composited-indicator");
        }

        add (revealer);

        if (base_indicator.visible) {
            popover_manager.register_indicator (this);
            set_reveal (true);
        }

        base_indicator.close.connect (() => {
            popover_manager.close ();
        });

        base_indicator.notify["visible"].connect (() => {
            if (indicator_bar != null) {
                /* order will be changed so close all open popovers */
                popover_manager.close ();

                if (base_indicator.visible) {
                    popover_manager.register_indicator (this);
                    indicator_bar.insert_sorted (this);
                    set_reveal (base_indicator.visible);
                } else {
                    set_reveal (base_indicator.visible);
                    popover_manager.unregister_indicator (this);
                    // reorder indicators when indicator is invisible
                    display_widget.unmap.connect (indicator_unmapped);
                }
            } else {
                set_reveal (base_indicator.visible);
            }
        });

        add_events (Gdk.EventMask.SCROLL_MASK);
        add_events (Gdk.EventMask.SMOOTH_SCROLL_MASK);

        scroll_event.connect ((e) => {
            return display_widget.scroll_event (e);
        });

        button_press_event.connect ((e) => {
            if (display_widget.button_press_event (e) == Gdk.EVENT_STOP) {
                return Gdk.EVENT_STOP;
            }
            if (e.button == Gdk.BUTTON_SECONDARY && base_indicator.code_name == Wingpanel.Indicator.KEYBOARD) {
                if (popover_manager.get_visible (this)) {
                    popover_manager.current_indicator = null;
                } else {
                    popover_manager.current_indicator = this;
                }
                return Gdk.EVENT_STOP;
            }
            return Gdk.EVENT_PROPAGATE;
        });

        gesture_controller = new Gtk.GestureMultiPress (this);
        gesture_controller.pressed.connect ((n_press, x, y) => {
            if (display_widget is Widgets.AvatarWidget) {
                var avatar = (Widgets.AvatarWidget) display_widget;
                double ax = x;
                double ay = y;
                if (display_widget.get_realized () && get_realized ()) {
                    int dest_x, dest_y;
                    if (translate_coordinates (display_widget, (int) x, (int) y, out dest_x, out dest_y)) {
                        ax = dest_x;
                        ay = dest_y;
                    }
                }
                if (!avatar.is_point_inside (ax, ay)) {
                    gesture_controller.set_state (DENIED);
                    return;
                }
            }
            popover_manager.current_indicator = this;
            gesture_controller.set_state (CLAIMED);
        });

        motion_controller = new Gtk.EventControllerMotion (this) {
            propagation_phase = CAPTURE
        };

        motion_controller.enter.connect ((x, y) => {
            handle_motion_scrub (x, y);
        });

        motion_controller.motion.connect ((x, y) => {
            handle_motion_scrub (x, y);
        });

        set_reveal (base_indicator.visible);
    }

    private void handle_motion_scrub (double x, double y) {
        if (popover_manager.current_indicator != null && !popover_manager.get_visible (this)) {
            if (display_widget is Widgets.AvatarWidget) {
                var avatar = (Widgets.AvatarWidget) display_widget;
                double ax = x;
                double ay = y;
                if (display_widget.get_realized () && get_realized ()) {
                    int dest_x, dest_y;
                    if (translate_coordinates (display_widget, (int) x, (int) y, out dest_x, out dest_y)) {
                        ax = dest_x;
                        ay = dest_y;
                    }
                }
                if (!avatar.is_point_inside (ax, ay)) {
                    return;
                }
            }
            popover_manager.current_indicator = this;
        }
    }

    private void indicator_unmapped () {
        base_indicator.get_display_widget ().unmap.disconnect (indicator_unmapped);
        indicator_bar.remove (this);
    }

    public void set_transition_type (Gtk.RevealerTransitionType transition_type) {
        revealer.set_transition_type (transition_type);
    }

    public void set_content_margin_end (int margin_end) {
        if (revealer != null && revealer.margin_end != margin_end) {
            revealer.margin_end = margin_end;
        }
    }

    private void set_reveal (bool reveal) {
        if (!reveal && popover_manager.get_visible (this)) {
            popover_manager.current_indicator = null;
        }

        revealer.set_reveal_child (reveal);
    }
}
