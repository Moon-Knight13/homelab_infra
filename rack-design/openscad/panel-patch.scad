// Lab-Rax: 8-Port Keystone Patch Panel (1U)
// Matches TL-SG108E 8-port switch below it.
// Standard keystone jack opening: 14.5 × 16mm.
// Print: flat on bed (face up). Single piece — 270mm < Bambu A1 256mm? No,
// full width with ears = 300mm. Print in left+right halves like shelves,
// or print without ears and bolt ear adapters on.
//
// Alternative: buy Delock 10" 12-port (254mm wide, ~£12). Fits in 270mm
// rack with 8mm gap each side. This file exists for custom-fit option.

include <lib/params.scad>
use <shelf.scad>

// Keystone port dimensions
ks_w = 14.5;       // keystone opening width
ks_h = 16;         // keystone opening height
ks_spacing = 22;   // center-to-center between ports
port_count = 8;

// Panel dimensions
panel_w = rack_internal_w;  // 270mm
panel_h = u_height;         // 44.45mm (1U)
panel_t = 4;                // panel thickness

// Label strip
label_h = 8;
label_offset = 3;  // below keystone row

module patch_panel() {
    ports_total_w = (port_count - 1) * ks_spacing;
    x_start = (panel_w - ports_total_w) / 2 + shelf_ear_w;

    difference() {
        union() {
            // Main panel face
            translate([shelf_ear_w, 0, 0])
                cube([panel_w, panel_t, panel_h]);

            // Left mounting ear
            ear(1);

            // Right mounting ear
            translate([shelf_ear_w + panel_w, 0, 0])
                ear(1);
        }

        // Keystone openings
        for (i = [0 : port_count - 1]) {
            translate([
                x_start + i * ks_spacing - ks_w/2,
                -0.1,
                panel_h/2 - ks_h/2 + 4
            ])
                cube([ks_w, panel_t + 0.2, ks_h]);
        }

        // Label slots below ports
        for (i = [0 : port_count - 1]) {
            translate([
                x_start + i * ks_spacing - ks_w/2,
                panel_t/2 - 0.3,
                panel_h/2 - ks_h/2 - label_offset - label_h + 4
            ])
                cube([ks_w, 0.6, label_h]);
        }

        // Cable management slots (rear, between ports)
        for (i = [0 : port_count - 2]) {
            translate([
                x_start + i * ks_spacing + ks_spacing/2 - 3,
                -0.1,
                panel_h - 8
            ])
                cube([6, panel_t + 0.2, 6]);
        }
    }
}

patch_panel();
