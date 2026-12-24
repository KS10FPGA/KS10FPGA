#
# Copyright 2026 Rob Doyle
# SPDX-License-Identifier: GPL-2.0
#

#
# ITS for the KS10, without network interfaces
#  The image is a SIMH-format RP06 disk, the same format the KS10 FPGA uses
#  on the SD Card.
#

all : its.rp06

its.rp06 : its.rp06.xz
	xzcat $< > $@

#
# Clean everything up
#

clean :
	rm -f its.rp06 *~ .*~
