#
# Copyright 2022 Rob Doyle
# SPDX-License-Identifier: GPL-2.0
#

all:
	make -C KS10\ Diagnostics
	make -C KS10\ Microcode
	make -C TOPS10
	make -C TOPS20
	make -C ITS
	make -C RED\ PACK\ 405A2

clean :
	make -C KS10\ Diagnostics clean
	make -C KS10\ Microcode clean
	make -C TOPS10 clean
	make -C TOPS20 clean
	make -C ITS clean
	make -C RED\ PACK\ 405A2 clean

.PHONY: clean
clean:
	rm -f console

archive_all:
	tar -czvf ks10_code_all_`date '+%y%m%d'`.tgz *
