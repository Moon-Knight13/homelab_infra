// Lab-Rax: Beelink ME Mini (Peanut) Shelf (3U)
// Device: 99 × 99 × 99mm cube. 3U = 133mm height gives 34mm airflow above.
// Total shelf width: 99 + 8 + 30 (ears) = 137mm — single piece print.
// Rear support ears for stability (NAS with multiple NVMe = valuable data).

include <lib/params.scad>
use <shelf.scad>

shelf(
    device = peanut,
    height_u = 3,
    lips = true,
    vent = true,
    rear_support = true
);
