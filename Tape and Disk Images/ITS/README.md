<!--
Copyright 2026 Rob Doyle
SPDX-License-Identifier: GPL-2.0
-->

# ITS RP06 System Disk

This directory has a single file:

its.rp06.xz
  - ITS RP06 system disk for the KS10, compressed with xz.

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
$ <b>sudo dd if=its.rp06 of=/dev/sdX bs=1024 seek=$((3*1048576)) conv=notrunc</b>
$ <b>sync</b>
</pre>

Check the device name with lsblk first: dd overwrites whatever /dev/sdX is.

## What is on the disk

The image was built from the PDP-10/its repository
(https://github.com/PDP-10/its, commit f036013) with
"make EMULATOR=pdp10-ks". The KS10 FPGA has no IMP or Chaosnet interface,
so the network options in the DB machine configuration
(build/pdp10-ks/config.202) were turned off before the build:

<pre>
NETP==0  INETP==0  TCPP==0  IMPP==0  SSIMP==0  CHAOSP==0  CH11P==0
</pre>

The standard build enables them for SIMH, and that monitor stops with
"CHAOSNET INTERFACE NOT RESPONDING" on the FPGA.

## Microcode

ITS needs the ITS microcode, microcode/ITS/mcr.262 in this repository. The
FPGA powers up with the DEC microcode, so load the ITS microcode with the
console uc command before booting. Copy mcr.262 to the board next to the
console program first.

## Booting

Load the ITS microcode and boot the disk. Use --unit if the image is not in
unit 0. DSKDMP loads ITS, and Escape G (shown as $G) starts it:

<pre>
KS10> <b>uc --load=mcr.262</b>
KS10> <b>rp boot</b>
DSKDMP
<b>its</b>
<b>$G</b>
</pre>

ITS runs the Salvager, then comes up. Type ^Z on the console terminal to get
the attention of ITS, then log in with :LOGIN followed by any name.

## Shutting down

Shut ITS down cleanly before halting the KS10 or copying the image:

<pre>
*<b>:LOCK</b>
_<b>5KILL</b>
GO DOWN?
<b>Y</b>
PLEASE ENTER A BRIEF MESSAGE TO USERS, ENDED BY ^C
<b>^C</b>
_<b>Q</b>
*<b>:LOGOUT</b>
</pre>

5KILL takes the system down in five minutes. Wait for "SHUTDOWN COMPLETE",
then halt the KS10. To go back to the DEC
operating systems, load the DEC microcode (cram4k.mcr, made in the
"KS10 Microcode" directory) with uc --load, or program the FPGA again.
