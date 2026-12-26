// Lab-Rax Frame Post Section
// One vertical post segment, stackable via registration pins.
// Print: upright (Z = post height). 4 posts per rack, 3 sections each.

include <lib/params.scad>

module post_section(units = post_section_u) {
    h = units * u_height;

    difference() {
        union() {
            // Main body: solid rectangle
            cube([post_w, post_d, h]);

            // Registration pin extends below Z=0
            translate([post_w/2, post_d/2, 0])
                mirror([0, 0, 1])
                cylinder(d=reg_pin_d, h=reg_pin_len, $fn=32);
        }

        // --- Front face insert holes (Y=0 face) ---
        // One M5 heat-set insert per U, centered vertically in each U
        for (i = [0 : units-1]) {
            translate([post_w/2, -0.1, i * u_height + u_height/2])
                rotate([-90, 0, 0])
                cylinder(d=m5_insert, h=m5_insert_depth + 0.1, $fn=24);
        }

        // --- Inward side face insert holes (X = post_w face) ---
        // For shelf ear mounting. One per U.
        for (i = [0 : units-1]) {
            translate([post_w + 0.1, post_d/2, i * u_height + u_height/2])
                rotate([0, -90, 0])
                cylinder(d=m5_insert, h=m5_insert_depth + 0.1, $fn=24);
        }

        // --- Registration socket on top ---
        translate([post_w/2, post_d/2, h - reg_pin_len])
            cylinder(d=reg_pin_d + reg_tol, h=reg_pin_len + 0.1, $fn=32);

        // --- Weight relief pockets between mount rows ---
        pocket_inset = 5;
        pocket_margin_z = 14;
        for (i = [0 : units-1]) {
            z_lo = i * u_height + pocket_margin_z;
            z_hi = (i + 1) * u_height - pocket_margin_z;
            if (z_hi - z_lo > 2) {
                translate([pocket_inset, pocket_inset, z_lo])
                    cube([
                        post_w - 2*pocket_inset,
                        post_d - 2*pocket_inset,
                        z_hi - z_lo
                    ]);
            }
        }
    }
}

// Default render: single 5U section
post_section();
