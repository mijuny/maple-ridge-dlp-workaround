# Maple Ridge DLP workaround

A udev workaround that keeps an Intel Maple Ridge (JHL8540) Thunderbolt 4 card alive under two-way traffic on Linux.

The card's upstream PCIe port reports a Data Link Protocol Error (DLP). Linux treats it as fatal and resets the link. After that, the Thunderbolt controller stays dead until you reboot.

The workaround masks DLP on that one port. With the mask, our card ran two-way traffic for 10 minutes at a time with no failure and no data errors.

This is a workaround, not a root-cause fix. We think the bug is in the card's firmware (NVM 32.0) or in the link between the card and the motherboard chipset. We could not prove which.

## Symptom

You send heavy traffic through the card in both directions at once. In our case this was thunderbolt-net, the kernel's Thunderbolt networking driver. Within seconds to a few minutes the kernel logs:

```
pcieport 0000:00:1c.4: AER: Uncorrectable (Fatal) error message received from 0000:06:00.0
pcieport 0000:06:00.0: AER: PCIe Bus Error: severity=Uncorrectable (Fatal), type=Inaccessible, (Unregistered Agent ID)
thunderbolt 0000:08:00.0: AER: can't recover (no error_detected callback)
xhci_hcd 0000:3f:00.0: AER: can't recover (no error_detected callback)
pcieport 0000:00:1c.4: AER: Root Port link has been reset (0)
pcieport 0000:0a:01.0: pciehp: pcie_do_write_cmd: no response from device
pcieport 0000:00:1c.4: AER: device recovery failed
pcieport 0000:0a:00.0: Unable to change power state from D0 to D3hot, device inaccessible
```

Your bus numbers will differ.

After this, PCI config reads to the Thunderbolt controller (the NHI) and to the card's USB controller return `ffff`. All Thunderbolt and USB devices on the card are gone. PCI remove and rescan does not bring them back.

To check for the same error signature, run `sudo lspci -vvv` on the card's upstream port. That is the `8086:1136` device directly below the root port. Look for `DLP+` in `UESta`:

```
UESta:	DLP+ SDES- TLP- FCP- ...
UESvrt:	DLP+ ...
```

DLP is a generic error, so this alone does not prove you have the same bug.

## Tested hardware

| Part | Version |
|---|---|
| Card | Gigabyte GC-Maple Ridge rev 1.0, Intel JHL8540, NVM 32.0 |
| Motherboard | Gigabyte Z690 Gaming X DDR4, BIOS F29 |
| Slots | Both chipset PCIe 3.0 x4 slots |
| Kernel | Linux 7.2.15 (Arch Linux) |
| Mode | Firmware connection manager (ICM). The BIOS does not hand USB4 control to the OS. |
| Load | thunderbolt-net to a second Linux laptop through an OWC Thunderbolt Hub, plus a USB SSD on the card |

We ran with ASPM off on both ends of the link.

## What we tested

Each test ran thunderbolt-net in both directions, unless noted. Speeds are approximate averages.

| Test | Load (MB/s) | Result |
|---|---|---|
| Receive only | 2370 | OK for 3 min |
| Send only | 1983 | OK for 3 min |
| Both directions, PCIe Gen3 | 2083 in, 1250 out | Fatal after 37 s |
| Both directions, link forced to Gen2 | 1347 in, 763 out | First run OK for 3 min. Second run fatal after 16 s. |
| Card moved to the other x4 slot | 1867 in, 1386 out | Fatal after 19 s |
| Relaxed Ordering and Extended Tags off on the controller | 1786 in, 1312 out | Fatal after 10 s |
| `thunderbolt_net e2e=0` | 1180 in, 1577 out | Fatal after 99 s |
| **DLP masked** | 1943 in, 1186 out | **OK for 10 min**, about 1.8 TB moved |
| DLP masked, plus SSD reads | SSD 955, 1698 in, 1184 out | OK for 10 min |
| DLP masked, plus SSD reads and writes | SSD 528 read, 415 write, 1585 in, 1335 out | OK for 10 min |

In the masked runs, DLP still happened. In the first masked run, the port set the DLP status bit about 4 seconds in. The traffic kept flowing. The ssh streams reported no errors. After we dropped the page cache, both files written to the SSD matched the source byte for byte.

A few more observations:

- Moving the card to the other slot did not help. The fault follows the card.
- Forcing Gen2 did not help. This is not simple signal quality at 8 GT/s.
- The AER header log is not defined for DLP, so it does not show the cause. What it held was normal controller traffic: a 16-byte read completion to the controller, or a write to a ring index register.
- The port also logged a few correctable errors under load: 7, 1 and 1 in the three masked runs.

Raw samples are in [`evidence/`](evidence/).

## Why masking helps

DLP means the data link layer saw a protocol violation. We do not know what the link does to recover. We only know that traffic kept flowing and the data arrived intact.

The failure comes from the kernel's response. DLP is fatal by default, so the kernel resets the link. The `thunderbolt` and `xhci_hcd` drivers have no AER error handlers, so recovery fails. The controller does not come back after the reset.

Setting the DLP bit in the port's Uncorrectable Error Mask (`UEMsk`) stops the port from sending the fatal error message. The kernel never starts recovery, and the link keeps running. The status register (`UESta`) still records each DLP, so you can see that it happened.

## Trade-offs

- The kernel no longer hears about DLP errors on this port. Every other error type, device and link keeps full AER reporting.
- The mask applies to every matching upstream port in the system.
- If the link really failed, you would get no AER message. You would still see I/O errors and timeouts from the drivers.
- Data integrity in our tests rests on the checks above the link: TCP, ssh and file comparison.

## Install

You need `setpci` from pciutils.

```
sudo ./install.sh
```

The script installs two files and masks DLP right away:

- `/usr/local/sbin/maple-ridge-mask-dlp`: sets the DLP bit in `UEMsk`, only on ports of type "upstream".
- `/etc/udev/rules.d/91-maple-ridge-mask-dlp.rules`: runs the helper for every `8086:1136` device when it appears.

The card's downstream bridges share the same device ID. The helper skips them.

The rule fires at boot, on hotplug and on PCI rescan. It does not need to be in the initramfs, because the error only appears under load.

## Check the mask

```
sudo tools/check.sh
```

Example output:

```
0000:06:00.0 UEMsk=00000010 (DLP masked) UESta=00000010 (DLP seen since boot)
```

The helper also logs to the journal: `journalctl -t maple-ridge-mask-dlp -b`.

The DLP status bit stays set until you clear it. To clear it, write the bit back, using your port's address from `check.sh`:

```
sudo setpci -s 0000:06:00.0 ECAP_AER+4.l=00000010
```

## Remove

```
sudo ./uninstall.sh
```

This removes the files and clears the mask on the running system.

Remove the workaround if you replace the card, or if a firmware update fixes the bug. Then test the card again without the mask.

## Scope and limits

- We tested one card, one board and one kernel. Other Maple Ridge cards and boards may behave differently.
- The rule matches the Maple Ridge 4C bridge (`8086:1136`). The 2C bridge (`8086:1133`) is not covered.
- The rule also matches onboard JHL8540 controllers on motherboards and laptops. Those are untested.
- As of November 2026, Gigabyte publishes no NVM newer than 32.0 for this card, on its support page or on LVFS.
- Do not flash another vendor's NVM image onto the card. One report shows that it overwrites the controller's vendor and device identity ([fangl.ing](https://fangl.ing/post/5B64EE61-E120-4090-BB0E-F9A1B0BBE37B/)). A bad image can leave the controller unusable without an external SPI programmer.

## Separate issue: no host-to-host link with an Apple Silicon Mac

This is not caused by DLP, and the mask does not change it. We list it here because it affects the same card.

Thunderbolt networking between this card and a MacBook Pro (M2 Max, macOS 26.4.1) does not work. The link trains on one lane at 20 Gb/s. The kernel then asks the Mac for its XDomain properties, gets no answer, and gives up:

```
thunderbolt 0-503: requesting remote properties
thunderbolt 0-503: failed to request remote properties, retrying
thunderbolt 0-503: failed read XDomain properties from <mac-uuid>
thunderbolt 0-503: discovery failed, stopping handshake
```

The same happened with the Mac connected directly and through a Thunderbolt hub. The cable, the Mac's ports and macOS's Thunderbolt Bridge all work:

| Pair | Link | Result |
|---|---|---|
| This card ↔ Linux laptop (Intel Core Ultra 200, software connection manager) | 20 Gb/s, 1 lane | Works, about 1.5 GB/s over ssh |
| Linux laptop ↔ Mac | 40 Gb/s, 2 lanes | Works |
| This card ↔ Mac | 20 Gb/s, 1 lane | No peer, no `thunderbolt0` |

So the failure needs this card's firmware connection manager (NVM 32.0) on one side and the Mac on the other. Older reports show a Titan Ridge card in firmware mode working with an M1 Mac, so this may be specific to Maple Ridge or to this NVM.

## Related reports

We found no exact public duplicate. These are close:

- [Arch forum 287324](https://bbs.archlinux.org/viewtopic.php?id=287324): the same `type=Inaccessible` fatal and `thunderbolt ... can't recover (no error_detected callback)`, with a Thunderbolt 3 dock dropping off.
- [Arch forum 294831](https://bbs.archlinux.org/viewtopic.php?id=294831): a fatal DLP on a Thunderbolt 3 bridge (`8086:15ef`) with an eGPU, and failed recovery.
- [Proxmox forum 134932](https://forum.proxmox.com/threads/pcie-bus-errors-with-sonnet-twin-10g-sfp-thunderbolt-3-and-intel-nuc-12-extreme.134932/): correctable BadDLLP errors and a fatal on `8086:1136`, with a 10G Thunderbolt adapter.
- [LKML, April 2026](https://lists.openwall.net/linux-kernel/2026/04/28/98): a proposed patch for a Maple Ridge thunderbolt-net ring stall under concurrent load. This is a different failure, with no AER error.

If you see the same failure, please open an issue with your card, board, NVM version and kernel version.

## License

MIT. See [LICENSE](LICENSE).
