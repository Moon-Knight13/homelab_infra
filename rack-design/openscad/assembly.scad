// Lab-Rax Assembly (17U, U13-16 reserved for witcher, adjacent until racked)

include <lib/params.scad>

// --- Colors ---
c_post = [0.3, 0.3, 0.3, 0.9];
c_shelf = [0.2, 0.6, 0.8, 0.7];
c_device = [0.9, 0.5, 0.1, 0.5];
c_ups = [0.1, 0.1, 0.1, 0.5];
c_vent = [0.5, 0.5, 0.5, 0.3];
c_patch = [0.6, 0.6, 0.7, 0.8];
c_reserved = [0.4, 0.2, 0.6, 0.15];  // faint purple = reserved slot
c_witcher = [0.4, 0.2, 0.6, 0.4];
c_cap = [0.3, 0.3, 0.3, 0.6];

module device_block(dim, col) { color(col) cube(dim); }

module post_placeholder(units) {
    color(c_post) cube([post_w, post_d, units * u_height]);
}

module shelf_placeholder(w, d, u_pos) {
    translate([post_w, post_d, (u_pos - 1) * u_height])
        color(c_shelf, 0.4) cube([w, d, shelf_t]);
}

// === Center model ===
translate([-rack_outer_w/2 - 50, -rack_outer_d/2, -rack_total_h/2]) {

// === FRAME: 4 posts, 17U ===
post_placeholder(rack_units);
translate([post_w + rack_internal_w, 0, 0]) post_placeholder(rack_units);
translate([0, post_d + rack_depth, 0]) post_placeholder(rack_units);
translate([post_w + rack_internal_w, post_d + rack_depth, 0]) post_placeholder(rack_units);

// === U1-U3: UPS (3U) ===
translate([
    post_w + (rack_internal_w - 230) / 2,
    post_d + (rack_depth - 320) / 2, 5
]) device_block([230, 320, 3*u_height - 10], c_ups);
shelf_placeholder(rack_internal_w, rack_depth, 1);

// === U4: PDU (rear-mounted) ===
translate([post_w + 10, post_d + rack_depth - 40, 3*u_height + 10])
    device_block([rack_internal_w - 20, 35, 30], [0.3, 0.3, 0.1, 0.6]);

// === U5: Switch (1U) ===
translate([
    post_w + (rack_internal_w - switch_sg[0]) / 2,
    post_d + 10,
    4*u_height + (u_height - switch_sg[2]) / 2
]) device_block(switch_sg, c_device);
shelf_placeholder(rack_internal_w, rack_depth, 5);

// === U6: Patch panel (1U) ===
translate([post_w, post_d, 5*u_height])
    color(c_patch) cube([rack_internal_w, 4, u_height]);

// === U7-U9: Peanut (3U) ===
translate([
    post_w + (rack_internal_w - peanut[0]) / 2,
    post_d + 10, 6*u_height + shelf_t
]) device_block(peanut, c_device);
shelf_placeholder(rack_internal_w, rack_depth, 7);

// === U10-U11: Legion (2U) ===
translate([
    post_w + (rack_internal_w - legion[0]) / 2,
    post_d + 10, 9*u_height + shelf_t
]) device_block(legion, c_device);
shelf_placeholder(rack_internal_w, rack_depth, 10);

// === U12: Vent panel (1U) ===
translate([post_w, post_d, 11*u_height])
    color(c_vent) cube([rack_internal_w, rack_depth, 2]);

// === U13-U16: RESERVED for witcher (4U, empty) ===
// Dashed outline = reserved slot
translate([post_w + 5, post_d + 5, 12*u_height])
    device_block([rack_internal_w - 10, rack_depth - 10, 4*u_height], c_reserved);

// === U17: Top cap with exhaust fans ===
translate([post_w, post_d, 16*u_height])
    color(c_cap) cube([rack_internal_w, rack_depth, shelf_t + 5]);

// === WITCHER ADJACENT (until racked) ===
witcher_case = [215, 470, 460];
translate([
    rack_outer_w + 40,
    post_d + (rack_depth - witcher_case[1]) / 2,
    0
]) device_block(witcher_case, c_witcher);

// Cable runs: power + network from rack to witcher
translate([rack_outer_w + 5, post_d + rack_depth/2, 4*u_height]) {
    color([0.2, 0.2, 0.8, 0.6]) cube([35, 3, 3]);
    color([0.8, 0.2, 0.2, 0.6]) translate([0, 8, 0]) cube([35, 3, 3]);
}

} // end centering translate
