import Foundation

let usage = """
tapspike – throwaway spike for tapboard

  devices                              list multitouch devices and whether their actuator opens
  frames [--seconds 10] [--every N]    print raw touch frames
  record [--guided [--only a,b]] [--label L] [--seconds 6] [--out traces]
                                       record touch traces as JSON (guided: scripted scenarios)
  gate [--seconds 60] [--edge 0.08] [--steps 16] [--tick 6] [--no-haptic] [--quiet]
       [--hold drop|decouple|warp|hide|hybrid] [--tap session|hid]
       [--edge-mm 12] [--palm-mm 12] [--claim-after-mm 3] [--window-ms 30] [--release-mm 3] [--stop ID] [--no-bars] [--cue]
                                       claim touches that start in the right edge, drop their
                                       pointer events, fake slider with ticks, latency stats
  haptic [public|actuator] [--ids 1-16] [--arg1 0 --arg2 0 --arg3 0] [--interval 1.2]
                                       play haptic patterns
  hid [--match text]                   list HID devices
  seize [--match trackpad] [--usage 1:2] [--seconds 8]
                                       seize a HID device briefly; does the pointer stop?
  permissions [--request]              show (or request) TCC permissions

  --device N selects one multitouch device (default: all)
"""

// Line-buffered even when stdout is a file (the app bundle runs with `open --stdout`).
setvbuf(stdout, nil, _IOLBF, 0)

let command = arguments.first ?? "help"
if !["help", "-h", "--help", "permissions", "hid"].contains(command) { loadMultitouch() }

switch command {
case "devices": commandDevices()
case "frames": commandFrames()
case "record": commandRecord()
case "gate": commandGate()
case "haptic": commandHaptic()
case "hid": commandHID()
case "seize": commandSeize()
case "permissions": commandPermissions()
default: print(usage)
}
