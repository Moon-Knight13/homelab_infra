// Lab-Rax: Top Cap with 2× 120mm Exhaust Fans
// Spans full rack width, mounts atop the last post section.
// Fans blow upward, pulling hot air from witcher section out.
//
// 120mm fan: 120×120×25mm body, 105mm hole spacing, M4 screws.
// 2× 120mm side-by-side = 240mm < 270mm internal width.
//
// Print: two halves joined at center (270mm + ears > 256mm).

include <lib/params.scad>
use <shelf.scad>

// Fan specs (120mm)
fan_size = 120;
fan_hole_spacing = 105;
fan_screw = 4.3;         // M4 clearance
fan_cutout_d = 115;      // central airflow opening

// Cap dimensions
cap_w = rack_internal_w;
cap_d = rack_depth;
cap_t = 5;               // plate thickness
cap_lip = 10;            // downward lip for post engagement

// Fan positions (2× 120mm centered in plate)
fan_gap = 10;
fan_x = [(cap_w - 2*fan_size - fan_gap) / 2 + fan_size/2,
          (cap_w + fan_gap) / 2 + fan_size/2];
fan_y = cap_d / 2;

module fan_cutout_120() {
    // Central airflow hole
    cylinder(d=fan_cutout_d, h=cap_t + 2, $fn=48);
    // 4× screw holes
    for (dx = [-1, 1])
        for (dy = [-1, 1])
            translate([dx * fan_hole_spacing/2, dy * fan_hole_spacing/2, 0])
                cylinder(d=fan_screw, h=cap_t + 2, $fn=16);
}

module fan_guard(d, spokes=8) {
    // Protective finger guard (printed)
    difference() {
        cylinder(d=d, h=1.5, $fn=48);
        cylinder(d=d - 6, h=3, $fn=48);
    }
    for (i = [0 : spokes-1]) {
        rotate([0, 0, i * 360/spokes])
            translate([-1, 0, 0])
                cube([2, d/2, 1.5]);
    }
    // Hub
    cylinder(d=15, h=1.5, $fn=24);
}

module top_cap() {
    difference() {
        union() {
            // Main plate
            translate([shelf_ear_w, 0, 0])
                cube([cap_w, cap_d, cap_t]);

            // Mounting ears
            ear(1);
            translate([shelf_ear_w + cap_w, 0, 0])
                ear(1);
            translate([0, cap_d, 0])
                ear(1);
            translate([shelf_ear_w + cap_w, cap_d, 0])
                ear(1);

            // Downward lip for alignment (front + rear)
            translate([shelf_ear_w, 0, -cap_lip])
                cube([cap_w, shelf_lip_t, cap_lip]);
            translate([shelf_ear_w, cap_d - shelf_lip_t, -cap_lip])
                cube([cap_w, shelf_lip_t, cap_lip]);
        }

        // Fan cutouts
        for (fx = fan_x) {
            translate([shelf_ear_w + fx, fan_y, -1])
                fan_cutout_120();
        }
    }

    // Fan guards on top (decorative + safety)
    for (fx = fan_x) {
        translate([shelf_ear_w + fx, fan_y, cap_t])
            fan_guard(fan_cutout_d);
    }
}

top_cap();
