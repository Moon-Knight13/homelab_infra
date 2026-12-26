// Lab-Rax: Legion Laptop Sliding Tray (2U)
// Lenovo Legion Y520: 265mm across rack, 380mm front-to-back.
// Pull-out for crash-cart access (open lid for screen/keyboard).
//
// Design: tray on printed slide rails.
//   - Fixed rails bolt to rack posts (C-channel)
//   - Tray has runners that slide in channels
//   - Full extension: tray protrudes ~300mm forward
//   - Gravity + friction keeps tray in; printed catch prevents fallout
//
// Print: tray in 2 halves (265mm + ears > 256mm barely, split for safety).
//        Rails: 2× left, 2× right (each ~400mm, print in 2 pieces joined).

include <lib/params.scad>
use <shelf.scad>

// Tray dimensions
tray_w = legion[0] + 8;     // 273mm (265 + 4mm clearance each side)
tray_d = rack_depth;        // 400mm (full rack depth)
tray_t = 4;                 // floor thickness
tray_h = 2 * u_height;     // 2U total height allowance

// Slide rail profile
rail_h = 15;                // rail channel height
rail_w = 8;                 // rail width
rail_wall = 2;              // channel wall thickness
runner_clearance = 0.5;     // clearance between runner and channel

// Catch
catch_h = 5;
catch_w = 10;

module slide_rail(length) {
    // C-channel profile extruded along Y
    // Bolts to post inner face via ear
    difference() {
        union() {
            // Channel body
            cube([rail_w, length, rail_h]);
            // Mounting tab (extends outward to bolt to post)
            translate([-shelf_ear_w, 0, 0])
                cube([shelf_ear_w, length, rail_h]);
        }
        // Channel groove (runner slides in this)
        translate([rail_wall, -0.1, rail_wall])
            cube([rail_w - 2*rail_wall, length + 0.2,
                  rail_h - 2*rail_wall]);
    }
    // M5 hole in mounting tab
    translate([-shelf_ear_w/2, length/2, rail_h/2])
        rotate([0, 90, 0])
            cylinder(d=m5_clear, h=shelf_ear_w + 0.2, $fn=16);
}

module tray_runner(length) {
    // Runner strip that slides inside the rail channel
    rw = rail_w - 2*rail_wall - 2*runner_clearance;
    rh = rail_h - 2*rail_wall - 2*runner_clearance;
    cube([rw, length, rh]);
}

module laptop_tray() {
    // Main tray floor
    translate([shelf_ear_w, 0, rail_h])
    difference() {
        cube([tray_w, tray_d, tray_t]);

        // Ventilation under laptop
        vent_cols = floor((legion[0] - 20) / vent_pitch);
        vent_rows = floor((legion[1] - 20) / vent_pitch);
        for (c = [0 : vent_cols])
            for (r = [0 : vent_rows])
                translate([
                    (tray_w - legion[0])/2 + 10 + c * vent_pitch,
                    10 + r * vent_pitch,
                    -0.1
                ])
                    cylinder(d=vent_d, h=tray_t + 0.2, $fn=12);
    }

    // Runner strips (left and right, under tray)
    rw = rail_w - 2*rail_wall - 2*runner_clearance;
    rh = rail_h - 2*rail_wall - 2*runner_clearance;
    // Left runner
    translate([shelf_ear_w - rw, 0, rail_wall + runner_clearance])
        tray_runner(tray_d);
    // Right runner
    translate([shelf_ear_w + tray_w, 0, rail_wall + runner_clearance])
        tray_runner(tray_d);

    // Front lip (keeps laptop from sliding forward)
    translate([shelf_ear_w, 0, rail_h])
        cube([tray_w, shelf_lip_t, shelf_lip_h]);

    // Rear catch (prevents tray from sliding out completely)
    translate([shelf_ear_w + tray_w/2 - catch_w/2,
               tray_d - catch_w,
               rail_h + tray_t])
        cube([catch_w, catch_w, catch_h]);

    // Pull handle (front, below tray)
    translate([shelf_ear_w + tray_w/2 - 30, -15, rail_h - 5])
        difference() {
            cube([60, 15, 10]);
            translate([3, 3, -0.1])
                cube([54, 15, 10.2]);
        }

    // Laptop placeholder
    %translate([
        shelf_ear_w + (tray_w - legion[0])/2,
        10,
        rail_h + tray_t
    ])
        color([0.9, 0.5, 0.1, 0.4])
        cube(legion);
}

module drawer_assembly() {
    // Fixed rails (bolt to posts)
    // Left rail
    translate([shelf_ear_w - rail_w, 0, 0])
        slide_rail(rack_depth);
    // Right rail
    translate([shelf_ear_w + tray_w, 0, 0])
        slide_rail(rack_depth);

    // Sliding tray (shown in closed position)
    laptop_tray();
}

drawer_assembly();
