# Eye of Harmony Control

OpenComputers program that keeps an Eye of Harmony (EOH) running in GTNH 2.7.4. Inspired by
[GTNH-OC-God-Forge-Control](https://github.com/Navatusein/GTNH-OC-God-Forge-Control).

The EOH swallows everything in its input hatches, and any excess costs yield and success chance: 1% too much
already loses 8.6% of both. This program delivers exactly the missing amount, then starts the run.

- Reads the planet block and the stored Astral Arrays, and works out the amounts itself.
- Without Astral Arrays it fills hydrogen and helium; with them, Condensed Raw Stellar Plasma Mixture.
- Can run only while chosen items or fluids are below a limit, or while a redstone signal is on.
- Safe to restart at any moment: it plans from what the EOH reports, not from its own count.

It cannot swap planet blocks. The EOH controller slot does not accept automation in 2.7.4, so you choose the planet.

## Parts

- Computer with a graphics card, screen, keyboard, hard disk with OpenOS, and a Lua 5.3 CPU
- 2 Adapters, connected to the computer
- Database Upgrade (any tier), in one of the adapters
- Inventory Controller Upgrade, in the adapter at the EOH (optional, reads the planet block)
- ME Dual Interface (the full block) with one encoded **fluid** pattern in its first slot. The contents of the
  pattern do not matter, the program rewrites it.

## Setup

1. Put one adapter against the EOH controller, the other against the ME Dual Interface.
2. Put the interface against the front of an input hatch. Nothing else that holds fluids may touch the interface.
   The EOH needs two input hatches to form. One of them can stay unused. Use normal hatches, not ME ones, and
   make sure nothing else fills them.
3. Connect the interface to an AE network that has:
   - the hydrogen and helium, or the stellar plasma
   - a Fluid Discretizer
   - a free crafting CPU. The default settings need about 8 MB (1 byte per 1000 L); lower `maxPerRequest` for less.
4. Turn blocking mode off in the interface.
5. Put the program on the computer, see [Install and update](#install-and-update).
6. Edit `config.lua`. Set `batchSize` to the capacity of your input hatch or less. If you have no Inventory
   Controller Upgrade, also set `planet`.
7. Start it:

       cd /home/eoh
       main

To start it on boot, add those two lines to `/home/.shrc`.

## Install and update

With an Internet Card (the GitHub repository must be public):

    cd /home
    wget https://raw.githubusercontent.com/Cethannel/gtnh_open_computers/master/eoh-install.lua
    eoh-install

To update, quit the program and run `eoh-install` again. It keeps your `config.lua` and saves the current defaults as
`config.default.lua`. GitHub can take a few minutes to serve a new push. To install from a fork or another branch, use
`eoh-install USER/REPO BRANCH`.

Without an Internet Card, copy the `eoh` folder into the disk's folder in the world save:
`saves/<world>/opencomputers/<disk address>/home/eoh`.

## Use

| Key | Action |
| --- | --- |
| Q | Quit. The EOH finishes its current run. |
| P | Pause or resume. The current step still finishes. |
| Enter | Try again after an error |

The program turns the EOH off while filling and on when the amounts are exact. Turning the EOH off yourself during a
run stops the program after that run, until you press Enter.

Filling moves at most about one `batchSize` per second per hatch, so a bigger hatch makes it faster.

## When it stops

| Message | What to do |
| --- | --- |
| Filled but not starting | Usually too little EU in your wireless network. It starts by itself once there is enough. |
| Fluid stopped arriving | Check the interface position, the hatch size against `batchSize`, and the EOH structure. |
| AE refused the feed job | Use a bigger crafting CPU or lower `maxPerRequest`. |
| EOH is overfilled | Internal fluid cannot be taken out. Insert a higher tier planet, or raise `maxOverfillPenalty` and accept the loss. |
| Scanner output has no "..." line | The server is not in English. Copy the fluid names from the scanner into `fluidLabels`. |

## Tests

`tests/run.lua` simulates the EOH, its hatch and AE2, including random restarts and failing components:

    lua tests/run.lua
    lua tests/installer.lua
