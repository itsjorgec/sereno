# Capability set v2 on real hardware — first writes (ADR 0034 §10)

Date: 2026-11-07. Status: fan write done with the owner present; the covering write cannot be verified on the
owner's Home. Build: main
`534095a` (before the fixes below).

## What was observed

1. **A HomeKit fan.** The owner dragged Fan speed on the device page. The fan went to 25 %, the read-back was 25 %,
   and the Changed cell read "Not verified · read back 25%" in the warning colour. These fans only take
   25 / 50 / 75 / 100 %.
2. **An ecobee thermostat.** Target temperature showed 69.4 °F while the thermostat holds 69.5 °F: HomeKit stores
   20.8 °C and Sereno converts that back to 69.44 °F, printed to one decimal. Heating threshold read 69.4 °F,
   cooling threshold 74.5 °F, the temperature reading 71.8 °F.

Latency was not measured.

## Causes

1. `DevicesModel.send` discarded the value `DeviceHub.write` returns (the value as written, snapped to the
   characteristic's step and clamped, ADR 0034 §6) and verified the read-back against the slider's number. The
   write itself was correct; only the status was wrong.
2. The UI knew no device's min, max or step (`Device.capabilityRanges` was deferred, ADR 0034 §9), so the slider
   moved in whole numbers over static bounds and the temperature number had no step to round to.

## What changed (same day, branch `p1/caps-ranges`)

- The written value flows through the device page's writer, so verification expects it and the knob shows it.
- A read-back that is a different number, and not the value before the write, means the device rounded it (the
  value moved): "Rounded to 25% by the device" in tertiary text, not an error (D-114). This covers a fan that
  reports no step but rounds on its own. A read-back equal to the value before the write means the device ignored
  it and still reads "Not verified · read back …".
- `Device.capabilityRanges` carries HomeKit's characteristic metadata (`HMCharacteristicMetadata.minimumValue`,
  `maximumValue`, `stepValue`, through `HAPMetadata`); sliders take it, snap to the step, tick up to 20 steps, and
  temperatures round to a display step from the device's step, so 20.8 °C with a 0.1 °C step reads 69.5 °F
  (D-115).

## Not known yet

- Which step the owner's fans report in their metadata (25, 1, or none). With 25 the slider steps in 25s and the
  write verifies; with none or 1 the slider moves freely and the row reads "Rounded to … by the device" after the
  fan rounds. Either way the row is no longer in error.
- The ecobee's reported step. 69.5 °F needs a step of 0.1 °C (display step 0.5 °F); with 0.5 °C it would step in
  whole °F and read 69 °F.

## Not verified on hardware

- A write to a covering's position (window covering, door, garage door). The owner's Home has none, so this was
  closed on 2026-11-09 as validated by the mapping tests and the simulator's Study Blind fixture only.
- Latency of any write was not measured.

### How to validate

If you have a HomeKit blind, shade, door or garage door: open the device's page in Sereno, drag Position to a new
value, and watch the row. It should read "Verified · N%" with N the value you set (or "Rounded to N% by the device"
if the device snaps it), and the covering should actually move. Report what the row said and whether the covering
moved, along with the device kind and make. A row that reads "Not verified" means the device ignored the write.
