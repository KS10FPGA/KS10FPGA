<!--
Copyright 2026 Rob Doyle
SPDX-License-Identifier: GPL-2.0
-->

# TOPS-20 RP06 System Disk with DECnet

This directory has a single file:

tops20-rob.rp06.gz
  - TOPS-20 4.1 RP06 system disk with DECnet-20 V2.1, compressed with gzip.

The disk image is created from the compressed file as follows:

<pre>
$ <b>make</b>
</pre>

The image is a SIMH-format RP06 disk. This is the same format that the KS10
FPGA uses on the SD Card, so the image can be copied into any disk slot on
the SD Card, or attached to an RP06 in SIMH. Each slot is 1 GiB long, and
unit n starts n GiB into the card. For example, to write the image to unit 3
from Linux:

<pre>
$ <b>sudo dd if=tops20-rob.rp06 of=/dev/sdX bs=1024 seek=$((3*1048576)) conv=notrunc</b>
$ <b>sync</b>
</pre>

Check the device name with lsblk first: dd overwrites whatever /dev/sdX is.

## What is on the disk

- TOPS-20 Monitor 4.1(5471) and Command processor 5.1(1354). The structure
  name is PS:.
- DECnet-20 V2.1 (Phase II), configured for a KDP line (KMC11 and DUP11).
- NFT 2(254) and FAL 2(201), rebuilt with Y2K fixes to DAPLIB:
  - dates received from other systems with two-digit years before 70 are
    taken as 20xx;
  - dates sent to other systems use a two-digit year and an upper-case month
    (for example 14-DEC-26 07:55:23), which RSX and VMS expect.

The DECnet node is DOYLE, address 124. Before connecting to HECnet, change the
NODE line in SYSTEM:4-1-CONFIG.CMD to your own node name and address, and
restart the system. TOPS-20 4.1 reads SYSTEM:4-1-CONFIG.CMD, not the
4-CONFIG.CMD named in the DECnet-20 documentation.

If another disk on the system also holds a structure named PS: (for example
the RED PACK), hide it while this disk is in use:

<pre>
KS10> <b>rp config --unit=2 --dpr=f</b>
</pre>

## DECnet

The KS10 FPGA does not have an Ethernet interface for the KS10. Instead the
console program bridges the DUP11 line to "DDCMP over TCP", the format SIMH
uses for its DUP11 and KDP, over the DE10-Nano Ethernet port. The other end
is normally a PyDECnet router with a DDCMP circuit in TCP mode, for example
"circuit KDP-0 DDCMP --mode tcp --local-port 4001 --remote-address ks10
--remote-port 4000". On the KS10 console:

<pre>
KS10> <b>dup attach --port=4000 --connect=router:4001 --speed=38400</b>
</pre>

See the console's dup attach help for the options.

DECnet-20 V2.1 is Phase II. Phase IV RSX systems reject a connect from TOPS-20
4.1 because TOPS-20 sends data immediately after its Connect Confirm, before
the remote system has acknowledged it. Connections from TOPS-20 to other
systems work. Connections from RSX to TOPS-20 need a PyDECnet that holds the
TOPS-20 messages until the remote system has acknowledged the Connect Confirm.

## Shutting down

Shut TOPS-20 down cleanly before halting the KS10 or copying the image:
type ^ECEASE on a terminal, wait for "Shutdown complete", then type "sh" at
the KS10 console and wait for the KS10 to halt.
