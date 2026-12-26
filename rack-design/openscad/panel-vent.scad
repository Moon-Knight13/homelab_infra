// Lab-Rax: Ventilation Panel (1U)
// Thermal break between always-on devices (below) and witcher (above).
// Two variants:
//   passive = true  → perforated plate only (default)
//   passive = false → 2× 80mm fan mounts (intake, blow upward into witcher)
//
// Position: U12 (between legion and witcher mATX tray)

include <lib/params.scad>
use <shelf.scad>

passive = true;  // set false for fan-mount variant

// 80mm fan specs
fan80 = 80;
fan80_hole = 71.5;
fan80_screw = 4.3;
fan80_cutout = 75;

// Panel dims
panel_w = rack_internal_w;
panel_d = rack_depth;
panel_t = 4;

// Slot vent pattern (fewer CSG ops than individual holes)
slot_w = 200;      // slot length
slot_h = 4;        // slot width
slot_rows = 20;    // number of rows

module vent_slot_panel(w, d, t) {
    row_pitch = (d - 20) / slot_rows;
    x0 = (w - slot_w) / 2;
    for (r = [0 : slot_rows - 1])
        translate([x0, 10 + r * row_pitch, -0.1])
            cube([slot_w, slot_h, t + 0.2]);
}

module fan80_cutout() {
    cylinder(d=fan80_cutout, h=panel_t + 2, $fn=36);
    for (dx = [-1, 1])
        for (dy = [-1, 1])
            translate([dx * fan80_hole/2, dy * fan80_hole/2, 0])
                cylinder(d=fan80_screw, h=panel_t + 2, $fn=16);
}

module vent_panel() {
    difference() {
        union() {
            // Flat plate
            translate([shelf_ear_w, 0, 0])
                cube([panel_w, panel_d, panel_t]);
            // Mounting ears
            ear(1);
            translate([shelf_ear_w + panel_w, 0, 0])
                ear(1);
        }

        if (passive) {
            translate([shelf_ear_w, 0, 0])
                vent_slot_panel(panel_w, panel_d, panel_t);
        } else {
            // 2× 80mm fan cutouts
            fan_gap = 20;
            for (fx = [panel_w/2 - fan80/2 - fan_gap/2,
                       panel_w/2 + fan80/2 + fan_gap/2]) {
                translate([shelf_ear_w + fx, panel_d/2, -1])
                    fan80_cutout();
            }
            translate([shelf_ear_w, 0, 0])
                vent_slot_panel(panel_w, panel_d, panel_t);
        }
    }
}

vent_panel();
