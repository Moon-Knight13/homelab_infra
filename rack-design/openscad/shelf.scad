// Lab-Rax Parametric Shelf Module
// Reusable shelf with mounting ears, lips, and ventilation.
// Shelves wider than print_max are split into left/right halves.

include <lib/params.scad>

// Ventilation hole grid cut from a plate
module vent_grid(w, d, t) {
    cols = floor((w - vent_pitch) / vent_pitch);
    rows = floor((d - vent_pitch) / vent_pitch);
    x0 = (w - cols * vent_pitch) / 2;
    y0 = (d - rows * vent_pitch) / 2;

    for (c = [0 : cols])
        for (r = [0 : rows])
            translate([x0 + c * vent_pitch, y0 + r * vent_pitch, -0.1])
                cylinder(d=vent_d, h=t + 0.2, $fn=16);
}

// Single mounting ear with M5 clearance hole
module ear(height_u) {
    h = height_u * u_height;
    difference() {
        cube([shelf_ear_w, post_d, h]);
        // M5 clearance hole, centered, at each U
        for (i = [0 : height_u - 1])
            translate([-0.1, post_d/2, i * u_height + u_height/2])
                rotate([0, 90, 0])
                cylinder(d=m5_clear, h=shelf_ear_w + 0.2, $fn=24);
    }
}

// Full shelf (may exceed print_max — see shelf_half for printable pieces)
module shelf(
    device,         // [w, d, h] device bounding box
    height_u = 1,   // shelf height in U
    lips = true,    // retaining lips on 3 sides (front open)
    vent = true,    // ventilation holes in floor
    rear_support = false  // rear mounting ears (for heavy devices)
) {
    dev_w = device[0];
    dev_d = device[1];
    clearance = 4;
    floor_w = dev_w + 2 * clearance;
    floor_d = dev_d + 2 * clearance;
    total_w = floor_w + 2 * shelf_ear_w;
    h = height_u * u_height;

    // Floor plate
    difference() {
        translate([shelf_ear_w, 0, 0])
            cube([floor_w, floor_d, shelf_t]);
        if (vent)
            translate([shelf_ear_w, 0, 0])
                vent_grid(floor_w, floor_d, shelf_t);
    }

    // Left ear
    ear(height_u);

    // Right ear
    translate([shelf_ear_w + floor_w, 0, 0])
        ear(height_u);

    // Lips (sides + rear, front open for sliding device in)
    if (lips) {
        // Left lip
        translate([shelf_ear_w, 0, 0])
            cube([shelf_lip_t, floor_d, shelf_lip_h]);
        // Right lip
        translate([shelf_ear_w + floor_w - shelf_lip_t, 0, 0])
            cube([shelf_lip_t, floor_d, shelf_lip_h]);
        // Rear lip
        translate([shelf_ear_w, floor_d - shelf_lip_t, 0])
            cube([floor_w, shelf_lip_t, shelf_lip_h]);
    }

    // Rear mounting ears (optional, for rear posts)
    if (rear_support) {
        translate([0, floor_d, 0])
            ear(height_u);
        translate([shelf_ear_w + floor_w, floor_d, 0])
            ear(height_u);
    }
}

// Split shelf: left or right half for printing on Bambu A1
module shelf_half(
    device,
    height_u = 1,
    side = "left",    // "left" or "right"
    lips = true,
    vent = true
) {
    dev_w = device[0];
    dev_d = device[1];
    clearance = 4;
    floor_w = dev_w + 2 * clearance;
    half_w = floor_w / 2;
    join_tab = 15;
    join_t = shelf_t;

    if (side == "left") {
        // Ear
        ear(height_u);
        // Half floor + join tab extending past center
        difference() {
            translate([shelf_ear_w, 0, 0])
                cube([half_w + join_tab, dev_d + 2*clearance, shelf_t]);
            if (vent)
                translate([shelf_ear_w, 0, 0])
                    vent_grid(half_w + join_tab, dev_d + 2*clearance, shelf_t);
        }
        // M4 join holes in tab (2 holes, stacked vertically)
        // (holes for bolting halves together — user drills or prints)
        if (lips) {
            translate([shelf_ear_w, 0, 0])
                cube([shelf_lip_t, dev_d + 2*clearance, shelf_lip_h]);
        }
    }

    if (side == "right") {
        mirror([1, 0, 0])
            shelf_half(device, height_u, "left", lips, vent);
    }
}
