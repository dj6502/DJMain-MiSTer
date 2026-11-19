# Input mapping on MiSTer

The real DJMain hardware has **no direction keys**. Each of 1P and 2P has
5 keys and a turntable (a dial that returns an 8-bit position), plus Start,
Coin and Test. In the MAME definition the turntable is also a single
`IPT_DIAL`. There are no left/right bits.

But the MiSTer mapping screen **always asks for the 4 directions first**.
A core has no way to declare "no directions needed", so this cannot be
avoided.

## Not enough inputs for the slots

| | Count |
|---|---|
| Slots the mapping screen asks for | 17 (4 directions + Key 1-5 + Start + Coin + Test + Effect + Key 6-9) |
| Real inputs on the PS beatmania controller | 9 (5 keys + Start + Select + 2 turntable directions) |

MiSTer does not let you map the same input to 2 slots, so a plain
one-by-one mapping always gets stuck.

## Mapping steps

**Pressing the USER button on the MiSTer skips the current slot.** Use this.

| Asked for | Map to |
|---|---|
| Right | Turntable clockwise |
| Left | Turntable counter-clockwise |
| Down | Skip with the USER button |
| Up | Skip with the USER button |
| Key 1-5 | The keys, from left to right |
| Start | Start on the controller |
| Coin / Test / Effect | Your choice. You may skip them |
| Key 6-9 | Used by Pop'n Music only. Skip with the USER button |

The first slot must be filled from the controller, because that is how
MiSTer decides which device is being set up. That is why it is convenient
to fill Right with the turntable.

Leaving Down / Up empty does no harm. The core also wires those 2 bits to
the turntable (Up is the same direction as Right, Down the same as Left),
but with no mapping they stay 0 forever and are simply unused.

## Pitfall: pads that identify themselves the old way do not work at all as is

With the USB adapter (WiseGroup JC-PS101U) plugged in, no input at all
reaches the core. The cause is on the MiSTer side.

MiSTer **does not send a controller's input to the core until it has given
the controller a player number**. The condition for giving a number is in
`Main_MiSTer/input.cpp`.

```c
if (!assign_btn && ev->type == EV_KEY && ev->value >= 1 && ev->code >= 256)
{
    for (int i = SYS_BTN_RIGHT; i <= SYS_BTN_START; i++)
    {
        if (ev->code == input[dev].mmap[i]) assign_btn = 1;
    }
}
```

`mmap` is the **global mapping table**. A device that has no table yet gets
the default table.

```c
static uint16_t def_mmap[] = {
	0x0321, 0x0320, 0x0323, 0x0322,   // directions
	0x0131, 0x0130, 0x0133, 0x0134,   // A B X Y
	0x0136, 0x0137, 0x013A, 0x013B,   // L R Select Start
	...
};
```

All of these are in the `0x130` range (the codes Linux uses for "gamepad
buttons"). But this adapter is an old type that identifies itself as a
"joystick", and its button codes are `0x121`-`0x12B`. Not one of them
matches the default table, so:

1. No button you press is in the default table
2. No player number is given
3. The core always receives 0

A PS5 controller works because its button codes are in the `0x130` range
and match the default table. **Neither the core nor MiSTer is broken.**

### Fix

Create a global mapping table. How the file name is built is also in
`input.cpp`.

```c
if (def || is_menu()) sprintfz(name, "input_%s%s_v3.map", id, ...);       // global
else sprintfz(name, "%s_input_%s%s_v3.map", core_name, id, ...);          // per core
```

So the global table is created **only when you run Define joystick buttons
in the Menu core (the core selection screen)**. If you define it inside a
game core, only a per-core table is created, and that does not help.

### Another pitfall: the axis only works in one direction

Even after the fix above, the turntable only worked in one direction. This
is also in `input.cpp`.

```c
int only_max = 1;
for (int n = 0; n < 4; n++)
    if (mmap[SYS_AXIS1_X + n] && ((mmap[SYS_AXIS1_X + n] & 0xFFFF) == ev.code)) only_max = 0;

if (ev.value < center - treshold && !only_max) axis_edge = 1;   // minus side
if (ev.value > center + treshold) axis_edge = 2;                // plus side
```

If the axis is **not registered as a stick axis**, `only_max = 1` and all
events on the minus side are thrown away. The fix is to register `ABS_Y` in
entry 25 (`SYS_AXIS1_Y`) of the global table. The value is the axis number
plus `0x20000`, so for `ABS_Y` it is `0x00020001`.

### Values used in this setup

`/media/fat/config/inputs/input_0925_8888_v3.map` (128 bytes, 32 values of 32 bits)

| Entry | Meaning | Value |
|---|---|---|
| 0 | RIGHT | `0x0303` (axis Y +) |
| 1 | LEFT | `0x0302` (axis Y -) |
| 2 | DOWN | `0x012A` (a button that never fires; fills the slot) |
| 3 | UP | `0x012B` (same as above) |
| 4-8 | A B X Y L | `0x0123` `0x0126` `0x0122` `0x0127` `0x0121` (keys 1-5) |
| 9 | R | `0x0124` (a button that never fires; fills the slot) |
| 10 | SELECT | `0x0129` |
| 11 | START | `0x0128` |
| 25 | `SYS_AXIS1_Y` | `0x00020001` (registers axis Y as a stick) |

An axis value is built as `0x300 | (axis number * 2) | direction`. `ABS_Y`
is axis number 1, so it is `0x302` (-) and `0x303` (+).

## Keyboard

Keys the core reads directly. They work regardless of the MiSTer mapping.

| Key | Action |
|---|---|
| 1 | 1P Start |
| 2 | 2P Start |
| 9 | Service coin |
| E | Effect |

Service coin is not on the mapping screen. 2P Start is on the keyboard
because 2P cannot press it unless a second controller is mapped.

## PS beatmania controller mapping (measured)

Taken by reading the raw `hidraw` reports through the USB adapter
(WiseGroup JC-PS101U). Reports are 7 bytes, 120 per second.

| Control | HID button | PSX button |
|---|---|---|
| Key 1 | 4 | □ |
| Key 2 | 7 | L1 |
| Key 3 | 3 | × |
| Key 4 | 8 | R1 |
| Key 5 | 2 | ○ |
| Start | 9 | Start |
| Select | 10 | Select |
| Turntable clockwise | axis Y = 0 | D-pad Up |
| Turntable counter-clockwise | axis Y = 255 | D-pad Down |
| Not moving | axis Y = 127 | - |

The turntable **only reports direction**. Spin speed does not show in the
value; it stays at 0 or 255. So the core makes the position steps at a fixed
speed (dial0/dial1 in `DJMain.sv`).

The speed is set by `Turntable speed` in the OSD. It says how many song list
entries a steady turn moves per second (the list moves one entry per 8
position units).

| Setting | Interval between position steps |
|---|---|
| 2/s | 17.1ms |
| 3/s | 11.4ms |
| 4/s (default) | 8.5ms |
| 6/s | 5.7ms |
| 8/s | 4.3ms |
| 12/s | 2.8ms |

If the spin direction is reversed, swap entries 0 and 1 in the per-core
mapping table. No resynthesis is needed.
