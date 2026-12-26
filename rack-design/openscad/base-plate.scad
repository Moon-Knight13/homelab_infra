// Lab-Rax: Base Plate
// Structural foundation. Posts bolt to it. Rubber feet on bottom.
// Distributes UPS weight (~10kg) across floor.
//
// Print: 2 halves joined at center (320mm outer width > 256mm).

include <lib/params.scad>
use <shelf.scad>

base_t = 6;         // thick for structural strength
foot_d = 20;        // rubber foot diameter
foot_h = 8;         // foot height (lifts rack for cable egress underneath)
foot_recess = 1.5;  // recess depth for adhesive rubber pad

module rubber_foot() {
    difference() {
        cylinder(d=foot_d, h=foot_h, $fn=24);
        // Recess for adhesive pad
        translate([0, 0, -0.1])
            cylinder(d=foot_d - 2, h=foot_recess + 0.1, $fn=24);
    }
}

module base_plate() {
    outer_w = rack_internal_w + 2 * shelf_ear_w;  // matches shelf total width
    outer_d = rack_depth + 20;  // slight overhang for stability

    difference() {
        union() {
            // Main plate
            cube([outer_w, outer_d, base_t]);

            // Post sockets (recesses that posts slot into)
            // Front-left
            translate([shelf_ear_w - 2, 0, base_t])
                cube([post_w + 4, post_d + 4, 5]);
            // Front-right
            translate([shelf_ear_w + rack_internal_w - 2, 0, base_t])
                cube([post_w + 4, post_d + 4, 5]);
            // Rear-left
            translate([shelf_ear_w - 2, outer_d - post_d - 4, base_t])
                cube([post_w + 4, post_d + 4, 5]);
            // Rear-right
            translate([shelf_ear_w + rack_internal_w - 2, outer_d - post_d - 4, base_t])
                cube([post_w + 4, post_d + 4, 5]);
        }

        // Post socket hollows (posts sit in these)
        translate([shelf_ear_w, 2, base_t - 0.1])
            cube([post_w, post_d, 6]);
        translate([shelf_ear_w + rack_internal_w, 2, base_t - 0.1])
            cube([post_w, post_d, 6]);
        translate([shelf_ear_w, outer_d - post_d - 2, base_t - 0.1])
            cube([post_w, post_d, 6]);
        translate([shelf_ear_w + rack_internal_w, outer_d - post_d - 2, base_t - 0.1])
            cube([post_w, post_d, 6]);

        // M5 bolt holes through base into posts (2 per post)
        for (px = [shelf_ear_w + post_w/2,
                   shelf_ear_w + rack_internal_w + post_w/2]) {
            for (py = [2 + post_d/3, 2 + 2*post_d/3]) {
                translate([px, py, -0.1])
                    cylinder(d=m5_clear, h=base_t + 0.2, $fn=16);
            }
            for (py = [outer_d - post_d + post_d/3,
                       outer_d - post_d + 2*post_d/3]) {
                translate([px, py, -0.1])
                    cylinder(d=m5_clear, h=base_t + 0.2, $fn=16);
            }
        }

        // Cable egress slot (rear center, under base)
        translate([outer_w/2 - 40, outer_d - 15, -0.1])
            cube([80, 15, base_t + 0.2]);
    }

    // Rubber feet (4 corners)
    inset = 15;
    for (x = [inset, outer_w - inset])
        for (y = [inset, outer_d - inset])
            translate([x, y, 0])
                mirror([0, 0, 1])
                    rubber_foot();
}

base_plate();
