#
# Copyright 2026 Rob Doyle
# SPDX-License-Identifier: GPL-2.0
#

#
# TOPS-20 4.1 with DECnet-20 V2.1
#  The image is a SIMH-format RP06 disk, the same format the KS10 FPGA uses
#  on the SD Card.
#

all : tops20-rob.rp06

tops20-rob.rp06 : tops20-rob.rp06.gz
	zcat $< > $@

#
# Clean everything up
#

clean :
	rm -f tops20-rob.rp06 *~ .*~
