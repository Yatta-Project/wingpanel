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

public class Wingpanel.Widgets.IndicatorPopover : Gtk.Popover {
    private static bool granite_fallback_loaded = false;

    private unowned Gtk.Widget? widget = null;

    private Gtk.Box container;

    public int max_end_margin { get; set; default = 0; }
    public int monitor_width { get; set; default = 0; }

    private static void ensure_granite_fallback_css () {
        if (granite_fallback_loaded) {
            return;
        }
        var screen = Gdk.Screen.get_default ();
        if (screen == null) {
            return;
        }
        granite_fallback_loaded = true;

        const string FALLBACK_CSS = """
            @define-color error_color #cc0000;
            @define-color warning_color #f9c440;
            @define-color success_color #26ab62;
            @define-color accent_color @theme_selected_bg_color;
            @define-color text_color @theme_fg_color;
            @define-color BLACK_300 #4d4d4d;
            @define-color BLACK_500 #333333;
            @define-color STRAWBERRY_300 #ed5353;
            @define-color STRAWBERRY_500 @error_color;
            @define-color STRAWBERRY_700 @error_color;
            @define-color LIME_300 #9bdb4d;
            @define-color LIME_700 #3a9104;
            @define-color LIME_900 #206b00;
            @define-color BANANA_300 #ffe16b;
            @define-color BANANA_500 #f9c440;
            @define-color BANANA_700 #d48e15;
            @define-color BANANA_900 #ad5f00;

            label.h1, .h1 label { font-size: 1.8em; font-weight: 700; }
            label.h2, .h2 label { font-size: 1.35em; font-weight: 600; }
            label.h3, .h3 label { font-size: 1.1em; font-weight: 600; }
            label.h4, .h4 label { font-size: 0.88em; font-weight: 700; opacity: 0.72; padding-top: 5px; padding-bottom: 4px; }
            popover label.h4 { margin: 2px 6px 2px 6px; padding: 4px 4px 2px 4px; }
            .primary { font-size: 1.2em; font-weight: 700; }
            .small-label, .small { font-size: 0.85em; }
            .dim-label, .dim { opacity: 0.6; }
            .accent { color: @accent_color; }
            .card { background-color: alpha(@theme_fg_color, 0.05); border: 1px solid alpha(@borders, 0.7); border-radius: 8px; }
            message-dialog.csd > .titlebar.default-decoration { padding: 0; min-height: 0; }
            message-dialog.csd > .titlebar label.title { font-size: 0.1px; color: transparent; text-shadow: none; -gtk-icon-shadow: none; }
        """;

        try {
            var provider = new Gtk.CssProvider ();
            provider.load_from_data (FALLBACK_CSS, FALLBACK_CSS.length);
            Gtk.StyleContext.add_provider_for_screen (
                screen,
                provider,
                Gtk.STYLE_PROVIDER_PRIORITY_FALLBACK
            );
        } catch (Error e) {
            warning ("Granite fallback CSS error: %s", e.message);
        }
    }

    construct {
        ensure_granite_fallback_css ();

        width_request = 256;
        modal = false;
        name = name + "/popover";
        position = Gtk.PositionType.BOTTOM;
        constrain_to = Gtk.PopoverConstraint.NONE;
        transitions_enabled = false;

        container = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            margin_top = 3,
            margin_bottom = 3
        };

        child = container;

        this.map.connect (() => {
            clamp_to_safe_bounds (get_allocated_width ());
        });
    }

    public override void size_allocate (Gtk.Allocation allocation) {
        base.size_allocate (allocation);
        clamp_to_safe_bounds (allocation.width);
    }

    public void clamp_to_safe_bounds (int alloc_width) {
        if (monitor_width <= 0 || max_end_margin <= 0) {
            return;
        }
        var pwin = get_parent_window ();
        if (pwin == null) {
            return;
        }
        int w = alloc_width;
        if (w <= 1) {
            Gtk.Requisition req;
            get_preferred_size (null, out req);
            w = req.width;
        }
        if (w <= 1) {
            return;
        }
        int max_x = monitor_width - max_end_margin - w;

        int cur_x, cur_y;
        pwin.get_position (out cur_x, out cur_y);

        if (cur_x > max_x) {
            pwin.move (max_x, cur_y > 0 ? cur_y : 30);
            this.queue_draw ();
        }
    }

    public void set_content (Gtk.Widget? content) {
        if (content == widget) {
            return;
        }

        if (widget != null) {
            container.remove (widget);
            widget = null;
        }

        if (content != null) {
            container.add (content);
            widget = content;
        }
    }
}
