// Lab-Rax: mATX Motherboard Tray (4U)
// Witcher: ASUS Prime H610M-K D4 + RTX 3060 + Phanteks Revolt SFX 650W
//
// Layout (top view, front at bottom):
//   ┌──────────────────────────────────┐
//   │          SFX PSU (rear)          │
//   │   ┌─────────────────────┐       │
//   │   │                     │       │
//   │   │   mATX board        │       │
//   │   │   244 × 244mm       │       │
//   │   │                     │       │
//   │   └─────────────────────┘       │
//   │   GPU on riser (above board)    │
//   └──────────────────────────────────┘
//        ↑ FRONT (airflow intake)
//
// Board lies flat. GPU parallel above via PCIe riser cable.
// SFX PSU behind board. Front open for airflow.
//
// Height budget (4U = 177.8mm):
//   Tray base:        4mm
//   Standoffs:        8mm
//   Board PCB:        2mm
//   CPU cooler:      37mm (NH-L9i) or 70mm (NH-L12S)
//   Spacer:          15mm
//   GPU:             40mm (dual slot)
//   Top clearance:   ~32mm (with NH-L12S) or ~72mm (with NH-L9i)
//
// IMPORTANT: Verify standoff positions against actual board before printing.

include <lib/params.scad>
use <shelf.scad>

// === Board mounting ===
standoff_h = 8;
standoff_d = 8;
standoff_hole_d = 3.2;  // M3 for motherboard screws

// mATX standoff positions [x, y] from board area bottom-left.
// Standard ATX/mATX positions (approximate, from ATX 2.2 spec).
// VERIFY against ASUS Prime H610M-K D4 before printing.
matx_holes = [
    [6.35,   10.16],     // A: rear-right
    [52.07,  10.16],     // C: rear, second col
    [96.52,  10.16],     // L: rear, center
    [157.48, 10.16],     // F: rear, fourth col
    [6.35,   165.10],    // B: mid-right
    [96.52,  165.10],    // M: mid-center
    [157.48, 165.10],    // J: mid, fourth col
    [20.32,  165.10],    // R: mATX specific
    [237.49, 10.16],     // K: rear-left (ATX, may not be on mATX)
];

// === GPU riser mount ===
riser_standoff_h = 60;  // height above tray base
riser_bracket_w = 20;
gpu_mount_spacing = 112; // between GPU bracket holes

// === SFX PSU bracket ===
psu_bracket_h = sfx_psu[2] + 5;  // PSU height + clearance
psu_bracket_t = 3;

// === Tray dimensions ===
tray_w = rack_internal_w;  // 270mm
tray_d = matx_board[1] + 20 + sfx_psu[1] + 10;  // board + gap + PSU + rear clearance
board_offset_x = (tray_w - matx_board[0]) / 2;  // center board
board_offset_y = 15;  // front clearance for airflow

module matx_standoff() {
    difference() {
        cylinder(d=standoff_d, h=standoff_h, $fn=24);
        translate([0, 0, -0.1])
            cylinder(d=standoff_hole_d, h=standoff_h + 0.2, $fn=16);
    }
}

module psu_bracket() {
    // L-bracket to hold SFX PSU in place
    // Base: bolts to tray floor
    cube([sfx_psu[0] + 10, psu_bracket_t, psu_bracket_h]);
    // Floor tab
    cube([sfx_psu[0] + 10, 15, shelf_t]);
}

module gpu_riser_bracket() {
    // Vertical bracket for GPU parallel mount
    // Two uprights with cross-bar
    for (x = [0, gpu_mount_spacing]) {
        translate([x, 0, 0])
            cube([riser_bracket_w, 3, riser_standoff_h]);
    }
    // Cross-bar at top
    translate([0, 0, riser_standoff_h - 5])
        cube([gpu_mount_spacing + riser_bracket_w, 3, 5]);
}

module matx_tray() {
    // === Base plate ===
    // With ventilation holes under board area
    difference() {
        union() {
            // Floor
            translate([shelf_ear_w, 0, 0])
                cube([tray_w, tray_d, shelf_t]);

            // Mounting ears (front pair)
            ear(4);
            translate([shelf_ear_w + tray_w, 0, 0])
                ear(4);

            // Rear mounting ears
            translate([0, tray_d, 0])
                ear(4);
            translate([shelf_ear_w + tray_w, tray_d, 0])
                ear(4);
        }

        // Ventilation holes under board area
        vent_x0 = shelf_ear_w + board_offset_x + 10;
        vent_y0 = board_offset_y + 10;
        vent_cols = floor((matx_board[0] - 20) / vent_pitch);
        vent_rows = floor((matx_board[1] - 20) / vent_pitch);
        for (c = [0 : vent_cols])
            for (r = [0 : vent_rows])
                translate([
                    vent_x0 + c * vent_pitch,
                    vent_y0 + r * vent_pitch,
                    -0.1
                ])
                    cylinder(d=vent_d, h=shelf_t + 0.2, $fn=12);
    }

    // === Motherboard standoffs ===
    for (pos = matx_holes) {
        translate([
            shelf_ear_w + board_offset_x + pos[0],
            board_offset_y + pos[1],
            shelf_t
        ])
            matx_standoff();
    }

    // === PSU bracket (rear, behind board) ===
    translate([
        shelf_ear_w + (tray_w - sfx_psu[0] - 10) / 2,
        board_offset_y + matx_board[1] + 15,
        shelf_t
    ])
        psu_bracket();

    // === GPU riser brackets (left side of board) ===
    translate([
        shelf_ear_w + board_offset_x + 20,
        board_offset_y + 40,
        shelf_t
    ])
        gpu_riser_bracket();

    // === Board placeholder (visualization only) ===
    %translate([
        shelf_ear_w + board_offset_x,
        board_offset_y,
        shelf_t + standoff_h
    ])
        color([0.1, 0.5, 0.1, 0.4])
        cube([matx_board[0], matx_board[1], matx_board[2]]);

    // === GPU placeholder ===
    %translate([
        shelf_ear_w + board_offset_x + 10,
        board_offset_y + 30,
        shelf_t + riser_standoff_h
    ])
        color([0.8, 0.2, 0.2, 0.3])
        cube([240, 112, 40]);

    // === PSU placeholder ===
    %translate([
        shelf_ear_w + (tray_w - sfx_psu[0]) / 2,
        board_offset_y + matx_board[1] + 20,
        shelf_t
    ])
        color([0.4, 0.4, 0.4, 0.4])
        cube(sfx_psu);
}

matx_tray();
