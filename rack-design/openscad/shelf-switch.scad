// Lab-Rax: TL-SG108E Switch Shelf (1U)
// First print candidate — simplest device, validates shelf pattern.
// Device: 158 × 101 × 25mm. Fits in 1U (44.45mm) with clearance.
// Total shelf width: 158 + 8 + 30 (ears) = 196mm — single piece print.

include <lib/params.scad>
use <shelf.scad>

shelf(
    device = switch_sg,
    height_u = 1,
    lips = true,
    vent = true,
    rear_support = false
);
