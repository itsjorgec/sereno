---
title: Connect your Home and devices
description: Give Sereno HomeKit access, find your devices, and keep the Mac ready to run Flows.
section: Getting started
order: 1
---

# Connect your Home and devices

Sereno works with the homes and accessories you already have in Apple's Home app. It does not pair accessories and
has no device list of its own: what Home knows, Sereno sees.

## Allow HomeKit access

The first time Sereno starts, macOS asks whether it may access your Home data. Allow it.

If you chose Don’t Allow, Sereno shows **Sereno can’t reach your Home**. Press **Open System Settings**, go to
**Privacy & Security › HomeKit**, turn Sereno on, and come back. The same steps are in **Settings › HomeKit**
under Access, with a button that opens that page.

At the bottom of the sidebar, the HomeKit health pill shows the connection: green "Connected · N devices", amber
"Reconnecting…", or red "Not authorized". Clicking it opens **Settings › HomeKit**, which lists the connection
state, the last event time, how many devices are reachable and a **Re-subscribe all** button for when events stop
arriving.

## Your devices

Open **Devices** in the sidebar. The table lists every accessory with its Room, Type, **Controls** (what Sereno can
set: on/off, brightness, a lock, a thermostat target) and **Readings** (what it can only read: temperature,
humidity, motion, contact, battery), plus when it was last seen. An unreachable device says "Unreachable" with how
long ago it was last seen, and its last known values are dimmed.

- Search, the **Filter** button and the menu in each column header narrow the table.
- Click a row to open the **device page**: every value, manual controls, and **Create Flow from this device**, which
  starts a new Flow with a Device Event trigger for the capability you pick.
- ⇧⌘[ and ⇧⌘] step to the previous and next device; ⎋ goes back to the table.

To add an accessory, pair it in the Home app. It appears in Sereno when HomeKit syncs. The **Add device** button
explains this and offers **Open Home app** and **Re-sync now**.

Each reading has a **capability** name that Flows use, such as `on_off`, `brightness`, `temperature` or `contact`.
The [Device Event](../actions/device-event.md) and [Device Action](../actions/device-action.md) pages list them.
A vendor characteristic that has no standard capability can be named in **Settings › Custom capabilities**.

## More than one home

With more than one home, a home picker sits at the top of the sidebar. It chooses which home's Flows, devices, runs
and dashboards you see; ⌃⌘1 to ⌃⌘9 pick the first nine homes. It never changes what runs: every enabled Flow in
every home keeps running.

Every Flow belongs to one home, and a Flow only uses devices in its own home. To copy a Flow to another home, use
**Duplicate to Home…** in the File menu or the Flow's menu in the sidebar; the copy is saved disabled.

## Keep the Mac ready

Flows run only while Sereno is open and the Mac is awake.

- **Settings › General** has **Launch at login**, **Menu-bar mode** (Sereno lives in the menu bar instead of the
  Dock) and **Keep awake**.
- When the Mac is set to sleep, a banner says so and offers **Open Energy settings**.
- A home hub (an Apple TV or HomePod) keeps remote and battery accessories responsive. Apple recommends one.
- Sunrise and sunset schedules need a location: set it in **Settings › General**.

Next: [Build your first Flow](your-first-flow.md).
