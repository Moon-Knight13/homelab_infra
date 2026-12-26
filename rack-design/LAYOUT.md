# Lab-Rax: 10" Rack Layout Plan

Issue: homelab_infra#60

## Rack Specifications

| Parameter | Value | Notes |
|-----------|-------|-------|
| Form factor | Modified 10-inch | Widened from 254mm for future mATX option |
| Internal width | 270mm | Accommodates Legion laptop (265mm across) |
| Internal depth | 400mm | Accommodates Legion laptop (380mm front-to-back) |
| Post cross-section | 25 × 40mm | Solid, M5 heat-set inserts |
| Total height | 17U (755mm) | 4 printable sections (5U + 5U + 5U + 2U) |
| Outer footprint | 320 × 480mm | Posts add 25mm/side (width), 40mm/side (depth) |
| Construction | 3D printed (Bambu A1) | 256mm max per piece; shelves print in halves |

## Device Placement (bottom to top)

```
┌─────────────────────────────────────────┐
│ U17  │ Top cap (2× 120mm exhaust fans)  │  ← hot air exits        Day-1
├──────┼──────────────────────────────────┤
│      │                                  │
│ U16  │  RESERVED: Witcher mATX tray     │  Empty until tray printed
│ U15  │  (AI compute, on-demand, WoL)    │  4U slot held for future
│ U14  │  Adjacent standalone until then  │  rack integration
│ U13  │                                  │
├──────┼──────────────────────────────────┤
│ U12  │ Ventilation panel                │  Thermal break           Day-1
├──────┼──────────────────────────────────┤
│ U11  │ Legion laptop sliding tray       │  265mm across, 380mm    Day-1
│ U10  │ (server + crash cart)            │  Pull forward, open lid
├──────┼──────────────────────────────────┤
│ U9   │                                  │
│ U8   │ Peanut (Beelink ME mini)         │  99mm cube NAS          Day-1
│ U7   │ shelf with ventilation           │  Always-on, low heat
├──────┼──────────────────────────────────┤
│ U6   │ Patch panel (8-port keystone)    │  Cat6                   Day-1
├──────┼──────────────────────────────────┤
│ U5   │ TL-SG108E switch shelf           │  158×101×25mm           Day-1
├──────┼──────────────────────────────────┤
│ U4   │ PDU / power strip (rear-mount)   │  Velcro to rear post    Day-1
├──────┼──────────────────────────────────┤
│ U3   │                                  │
│ U2   │ UPS (tower, on reinforced shelf) │  Heavy = bottom         Day-1
│ U1   │                                  │
└──────┴──────────────────────────────────┘
        ↑ Front (intake)          Rear (cables) ↑

        Until witcher racks:    ┌────────────────────┐
                                │  Witcher (own case) │  Standalone beside rack
                                │  iONZ KZ02 tower   │  UPS power + Zigbee plug
                                │  or 3U printed case │  1m patch cable to switch
                                └────────────────────┘
```

**Total: 17U frame.** U1-U12 populated day-1. U13-U16 reserved for witcher (empty).
When mATX tray is printed, witcher moves into U13-U16 with no rearrangement.

## Witcher — Adjacent Standalone

Witcher stays in its own case (iONZ KZ02 tower or future 3D-printed 3U case).
Not in rack for initial deployment. Reasons: most complex tray, not day-1 blocker.

| Aspect | Detail |
|--------|--------|
| Power | UPS PDU → Zigbee smart plug → witcher PSU (SFX 650W) |
| Network | TL-SG108E port 5 → 1m Cat6 patch cable → witcher eth0 |
| Monitoring | Zigbee plug → HA: power draw, idle detection, suspend/WoL |
| Position | Floor or shelf beside rack, right side (closest to switch) |
| Future | mATX tray (tray-matx.scad) designed, print when ready |

### Cable Routing to Witcher

```
Rack (rear)                     Witcher (beside rack)
    │                                │
    ├─ UPS PDU outlet ──1.5m C13──→ Zigbee plug → witcher PSU
    │                                │
    └─ Patch panel P5 ──1m Cat6───→ witcher eth0
```

Cables exit rack rear at U4-U5 level, run along floor/cable tray to witcher.

## Cooling Strategy

### Heat Sources

| Device | TDP/Draw | Cooling | Location | When |
|--------|----------|---------|----------|------|
| Peanut (N150) | ~15W | Internal fan or passive | U7-U9 | Day-1 |
| Legion (i5-7300HQ + GTX 1050 Ti) | ~65W | Laptop internal fans | U10-U11 | Day-1 |
| Witcher (i5-12600K + RTX 3060) | ~300W | Own case fans | Adjacent | Day-1 |
| Witcher (racked, future) | ~300W | Low-profile cooler + GPU fans | U13-U16 | Future |

**Day-1 in-rack:** ~80W worst-case, ~35W typical. Passive cooling sufficient.
**Future with witcher racked:** ~380W worst-case. Top cap exhaust fans needed.

### Airflow Design

```
                    ┌──── 2× 120mm exhaust fans (top cap) ────┐
                    │          ↑  hot air out  ↑              │  Day-1 or when witcher racks
                    ├──────────────────────────────────────────┤
  U13-U16  RESERVED │  Empty (witcher future slot)            │  Passive airflow through
                    ├──────────────────────────────────────────┤
  U12      VENT     │  Slotted panel                          │  Thermal break
                    ├──────────────────────────────────────────┤
  U10-U11  LEGION   │  Laptop fans → rear exhaust             │  ← warmest day-1
                    ├──────────────────────────────────────────┤
  U7-U9    PEANUT   │  Low power, passive convection OK       │
                    ├──────────────────────────────────────────┤
  U5-U6    NET      │  Switch + patch panel (no heat)         │
                    ├──────────────────────────────────────────┤
  U1-U4    POWER    │  UPS (internal fan) + PDU               │
                    └──────────────────────────────────────────┘
                              ↑  cool air in (front)  ↑
```

### Active vs Passive Decision

| Scenario | Recommendation |
|----------|---------------|
| Day-1 (peanut + legion, ~35-80W) | **Passive.** Open frame + empty 4U above = chimney effect. |
| Witcher racked (future, +300W) | **Active.** Top cap exhaust fans pull hot air out. |

Day-1: top cap fans installed but unpowered. Empty U13-U16 acts as chimney.
Future: connect fans to witcher PSU. Auto-spin when witcher wakes via WoL.

## Component Design Priority (Print Order)

| # | Component | Complexity | Status | File | Priority |
|---|-----------|-----------|--------|------|----------|
| 1 | Frame post (5U section) | Low | Designed | `post.scad` | **P1 — structural** |
| 2 | Base plate | Low | Designed | `base-plate.scad` | **P1 — structural** |
| 3 | Top cap (2× 120mm fans) | Low | Designed | `cap-top.scad` | **P1 — structural** |
| 4 | Switch shelf (1U) | Low | Designed | `shelf-switch.scad` | **P2 — first test** |
| 5 | Peanut shelf (3U) | Low | Designed | `shelf-peanut.scad` | **P3** |
| 6 | Legion sliding tray (2U) | Medium | Designed | `drawer-laptop.scad` | **P4** |
| 7 | UPS shelf (3U, reinforced) | Low | Designed | `shelf-ups.scad` | **P5** |
| 8 | Vent panel (1U, passive/fan) | Low | Designed | `panel-vent.scad` | **P6** |
| 9 | Patch panel (1U, 8-port) | Low | Designed | `panel-patch.scad` | **P6** |
| 10 | Witcher mATX tray (4U) | High | Designed | `tray-matx.scad` | **Deferred** |

## UDR7 Decision

Stays in living room near ONT. Not in rack. Rack connects to UDR7 via
existing Cat6 backbone to TL-SG108E (U4).

## Power Architecture

### UPS Sizing

| Scenario | Draw | Runtime (1500VA/900W) |
|----------|------|----------------------|
| Always-on (peanut + legion) | ~35W | ~90 min |
| + witcher beside rack | ~115W | ~25 min |
| + norvuna (desk 2, same circuit) | ~195W | ~15 min |
| All peak | ~630W | ~5 min |

**Recommendation:** 1500VA/900W pure sine wave tower UPS.
- Pure sine wave required for PSU compatibility (SFX/ATX PSUs need clean power).
- Tower form factor — no standard 10" rack-mount UPS exists.
- Candidates: APC BX1600MI (1600VA/900W), CyberPower CP1500EPFCLCD (1500VA/900W).
- Budget: ~£120-180.

### Power Distribution

```
Mains → UPS (U1-U3, tower on reinforced shelf)
           │
           └─→ PDU / surge strip (rear-mounted, U4 area)
                  │
                  ├─→ TL-SG108E (5V adapter, low draw)
                  ├─→ Peanut (45W internal PSU)
                  ├─→ Legion (65W laptop charger)
                  └─→ Zigbee smart plug → Witcher SFX PSU (adjacent, 1.5m cable)
```

PDU: 4-6 outlet surge-protected strip, velcro-mounted to rear posts.
One outlet feeds Zigbee smart plug positioned between rack and witcher.

### NUT Integration

UPS USB data cable → legion → NUT server container.
NUT triggers graceful shutdown sequence:
1. Witcher: shutdown if awake (via SSH from legion, then smart plug off)
2. Legion: shutdown (last server)
3. Peanut: shutdown LAST (NAS must flush writes)

## Network & Patch Panel

### Patch Panel (U5, 8-port Cat6 keystone)

```
Backbone (from UDR7, living room)
     │
     └─→ Patch panel port 1 ──→ TL-SG108E port 1 (uplink)
          Patch panel port 2 ──→ TL-SG108E port 2 → peanut eth0
          Patch panel port 3 ──→ TL-SG108E port 3 → peanut eth1
          Patch panel port 4 ──→ TL-SG108E port 4 → legion eth0
          Patch panel port 5 ──→ TL-SG108E port 5 → witcher eth0 (1m, adjacent)
          Patch panel port 6 ──→ TL-SG108E port 6 → desk 1 (frame dock)
          Patch panel port 7 ──→ TL-SG108E port 7 → desk 2 (norvuna)
          Patch panel port 8 ──→ TL-SG108E port 8 → spare
```

Port 5 (witcher) uses 1m patch cable exiting rear of rack to adjacent witcher.
All other patch cables 0.3m (internal rack runs).

Options:
- **Buy:** Delock 10" 12-port keystone (254mm, ~£12). Fits in 270mm rack.
- **Print:** Custom 8-port panel at exactly 270mm. OpenSCAD: `panel-patch.scad`.

## Cable Routing

- Power: UPS (U1-3) → PDU (rear) → all racked devices + witcher (via smart plug).
- Network: Backbone → patch panel (U5) → switch (U4) → devices.
- Witcher cables: exit rack rear at U4-U5, run along floor to adjacent witcher.
- Legion orientation: 265mm across rack, 380mm front-to-back.
  Ports (rear-left of laptop) face rack rear for clean cable egress.

## Print Strategy

- Bambu A1 build volume: 256 × 256 × 256mm
- Post sections: 25 × 40 × 222mm — single piece, easy print
- Shelves wider than 256mm: print in left/right halves, join with M4 bolts
- Material: PETG recommended (heat resistance, slight flex vs PLA brittleness)
- Infill: posts 40%, shelves 30%, lips 100%

## Hardware Needed

### 3D Print Hardware (fasteners)

- M5 × 8mm heat-set threaded inserts (qty: ~60)
- M5 × 10mm socket head cap screws (qty: ~40)
- M5 × 16mm socket head cap screws (qty: ~16, for deeper shelves)
- M4 × 12mm bolts + nuts (qty: ~16, shelf half-joining)
- 8mm × 25mm dowel pins (qty: ~16, post stacking registration)

### Rack Components (to procure)

| Item | Purpose | Est. Cost |
|------|---------|-----------|
| UPS 1500VA/900W pure sine wave | Power protection | £120-180 |
| PDU / surge strip (4-6 outlet) | Power distribution | £15-25 |
| Zigbee smart plug (energy monitoring) | Witcher power control via HA | £15-20 |
| 10" Cat6 patch panel (12-port keystone) | OR print `panel-patch.scad` | £10-15 |
| Cat6 keystone jacks (qty: 8) | Patch panel terminations | £10-15 |
| Cat6 patch cables 0.3m (qty: 7) | Patch panel → switch (internal) | £7-10 |
| Cat6 patch cable 1m (qty: 1) | Patch panel → witcher (adjacent) | £2 |
| 2× Noctua NF-A12x25 PWM (120mm) | Top cap exhaust (optional at 80W) | £50 |
| 4× adhesive rubber feet (20mm) | Base plate anti-vibration | £3 |
| PETG filament (~1.5kg) | All printed components (no mATX tray) | £25-35 |
| **Total estimate** | | **£260-355** |

### Deferred (witcher rack integration)

| Item | Purpose | Est. Cost |
|------|---------|-----------|
| PCIe 4.0 riser cable (~200mm) | GPU parallel mount in mATX tray | £15-25 |
| Low-profile CPU cooler (NH-L9i) | Witcher i5-12600K in 3-4U | £35-50 |
| PETG filament (~1kg) | mATX tray (4-piece print) | £15-20 |

### UPS Candidates

| Model | VA/W | Type | Approx dims (mm) | Notes |
|-------|------|------|-------------------|-------|
| APC BX1600MI | 1600/900 | Tower | 230×365×165 | Pure sine, USB, wide availability |
| CyberPower CP1500EPFCLCD | 1500/900 | Tower | 190×369×165 | Pure sine, LCD, USB |
| APC SMT1000I | 1000/700 | Tower/rack | 230×369×170 | SmartConnect, more expensive |

Verify exact dimensions against chosen model. Update `shelf-ups.scad` params before printing.
