// Lab-Rax: UPS Shelf (3U, reinforced)
// UPS sits as tower/desktop unit on reinforced shelf inside rack.
// No standard 10" UPS exists — tower units are the practical choice.
//
// Recommended: APC Back-UPS BX1600MI or similar ~1000-1500VA tower.
// Typical compact tower UPS: ~200-230W × 300-350D × 150-170H mm.
// Fits within 270mm rack width if < 270mm wide.
//
// Power budget (from planning consolidation):
//   Always-on (peanut + legion): ~35W
//   + witcher: ~115W
//   + norvuna: ~195W  (norvuna not in rack, but may draw from same UPS)
//   All peak: ~630W
//
// Recommendation: 1500VA/900W pure sine wave for headroom.
// Runtime at 35W: ~90 min (graceful shutdown easy).
// Runtime at 115W: ~25-30 min.

include <lib/params.scad>
use <shelf.scad>

// UPS placeholder dimensions (verify against chosen model)
ups_w = 230;
ups_d = 320;
ups_h = 170;

// Reinforced shelf: thicker floor, side walls
ups_shelf_t = 6;      // thicker for weight (~10kg UPS)
ups_lip_h = 15;       // taller lips to retain heavy UPS
ups_device = [ups_w, ups_d, ups_h];

module ups_shelf() {
    clearance = 4;
    floor_w = ups_w + 2 * clearance;
    floor_d = ups_d + 2 * clearance;

    // Reinforced floor
    difference() {
        translate([shelf_ear_w, 0, 0])
            cube([floor_w, floor_d, ups_shelf_t]);
        // Minimal venting (UPS fan handles own cooling)
        for (c = [0 : 3])
            for (r = [0 : 3])
                translate([
                    shelf_ear_w + floor_w/5 + c * floor_w/5,
                    floor_d/5 + r * floor_d/5,
                    -0.1
                ])
                    cylinder(d=8, h=ups_shelf_t + 0.2, $fn=12);
    }

    // Front + rear ears (4 mounting points for stability)
    ear(3);
    translate([shelf_ear_w + floor_w, 0, 0])
        ear(3);
    translate([0, floor_d, 0])
        ear(3);
    translate([shelf_ear_w + floor_w, floor_d, 0])
        ear(3);

    // Side walls (full height for retention)
    // Left
    translate([shelf_ear_w, 0, 0])
        cube([shelf_lip_t, floor_d, ups_lip_h]);
    // Right
    translate([shelf_ear_w + floor_w - shelf_lip_t, 0, 0])
        cube([shelf_lip_t, floor_d, ups_lip_h]);
    // Rear
    translate([shelf_ear_w, floor_d - shelf_lip_t, 0])
        cube([floor_w, shelf_lip_t, ups_lip_h]);
    // Front: half-height lip (access for buttons/display)
    translate([shelf_ear_w, 0, 0])
        cube([floor_w, shelf_lip_t, ups_lip_h / 2]);

    // Cross braces for rigidity (printed as part of floor)
    brace_w = 8;
    for (y = [floor_d/3, 2*floor_d/3]) {
        translate([shelf_ear_w, y - brace_w/2, 0])
            cube([floor_w, brace_w, ups_shelf_t + 3]);
    }

    // UPS placeholder
    %translate([
        shelf_ear_w + clearance,
        clearance,
        ups_shelf_t
    ])
        color([0.1, 0.1, 0.1, 0.4])
        cube([ups_w, ups_d, ups_h]);
}

ups_shelf();
