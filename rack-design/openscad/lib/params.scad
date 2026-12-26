// Lab-Rax Parametric Configuration
// Modified 10-inch rack for homelab (issue #60)
// All dimensions in millimeters

// === Rack geometry ===
u_height = 44.45;
rack_units = 17;             // 17U (3×5U + 1×2U). U13-16 reserved for witcher.
rack_internal_w = 270;
rack_depth = 400;

// === Post profile ===
post_w = 25;
post_d = 40;
wall = 3;
post_section_u = 5;  // 5U per section (222mm fits 256mm print vol). 18U = 4 sections (3×5U + 1×3U)

// === Mounting hardware (M5) ===
m5_clear = 5.3;
m5_insert = 6.4;
m5_insert_depth = 8;
m5_head_d = 9;
m5_head_h = 5;

// === Joining hardware (M4) ===
m4_clear = 4.3;
m4_nut_w = 7;    // across flats
m4_nut_h = 3.2;

// === Post stacking registration ===
reg_pin_d = 8;
reg_pin_len = 12;
reg_tol = 0.3;

// === Shelf defaults ===
shelf_t = 4;
shelf_ear_w = 15;
shelf_lip_h = 10;
shelf_lip_t = 2.4;

// === Ventilation ===
vent_d = 5;
vent_pitch = 8;

// === Print limits (Bambu A1) ===
print_max = 256;

// === Derived dimensions ===
rack_outer_w = rack_internal_w + 2 * post_w;
rack_outer_d = rack_depth + 2 * post_d;
rack_total_h = rack_units * u_height;
post_section_h = post_section_u * u_height;

// === Device dimensions ===
peanut = [99, 99, 99];
legion = [265, 380, 26];
matx_board = [244, 244, 1.6];
sfx_psu = [125, 100, 63];
switch_sg = [158, 101, 25];
