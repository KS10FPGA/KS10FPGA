////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   Read/Write Timing
//
// Details
//
// File
//   timing.v
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2012-2021 Rob Doyle
//
// This source file may be used and distributed without restriction provided
// that this copyright statement is not removed from the file and that any
// derivative work contains the original copyright notice and the associated
// disclaimer.
//
// This source file is free software; you can redistribute it and/or modify it
// under the terms of the GNU Lesser General Public License as published by the
// Free Software Foundation; version 2.1 of the License.
//
// This source is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE. See the GNU Lesser General Public License
// for more details.
//
// You should have received a copy of the GNU Lesser General Public License
// along with this source; if not, download it from
// http://www.gnu.org/licenses/lgpl.txt
//
////////////////////////////////////////////////////////////////////////////////

`default_nettype none
`timescale 1ns/1ps

`include "useq/crom.vh"
`include "useq/drom.vh"

module TIMING (
      input  wire         clk,          // Clock
      input  wire         rst,          // Reset
      input  wire [0:107] crom,         // Control ROM Data
      input  wire [0: 35] drom,         // Dispatch ROM Data
      input  wire         feSIGN,       // FE Sign
      input  wire         busWAIT,      // Memory Wait
      input  wire         ksSPEED,      // Run at KS10 speed
      input  wire         ksINH,        // KS10 speed inhibit (VMA holds an IO address)
      input  wire         ksREAD,       // Memory read cycle in progress
      output wire         clkenDP,      // Clock Enable
      output wire         clkenCR,      // Clock Enable Microsequencer
      output wire         ksWAIT        // KS10 speed stretch in progress
   );

   //
   // Fast Shift
   //
   // Details:
   //  The KS10 fast shifts while the FE is negative.
   //
   // Note:
   //  The obvious implementation shifts one count too many and shifts by one
   //  when the count is zero.  This is very counter-intuitive.
   //
   //  Be careful.  When the shift count is zero (FE = -1 or 1777) no shifts
   //  should be peformed.
   //
   // FIXME:
   //  This crazy fast shift stuff should be replaced by a microcode hack.
   //  The FPGA doesn't really require this fast shift implementation.
   //
   // Trace
   //  CSL5/E33
   //  CSL5/E44
   //  CSL5/E45
   //  CSL5/E52
   //  CSL5/E53
   //  CSL5/E54
   //  CSL5/E71
   //

   reg done;

   always @(posedge clk)
     begin
        if (rst)
          done = 0;
        else
          done = feSIGN & `cromMULTISHIFT;
     end

   //
   // KS10 Speed
   //
   // Details:
   //  The FPGA CPU runs several times faster than a real KS10.  A few
   //  diagnostics depend on KS10 instruction timing (for example the DSKDA
   //  BLT interrupt test expects a 1025 word BLT to take longer than the
   //  1 ms interval timer tick).  When ksSPEED is asserted the CPU clock
   //  enables follow the KS10 timing from the KS10 Technical Manual
   //  (EK-0KS10-TM-002, paragraphs 5.2 and 5.7.5):
   //
   //  1.  The KS10 T clock is 6.66 MHz (150 ns).  A microinstruction takes
   //      2+T T clocks, where T is the microinstruction T field (CRA6 T00
   //      and T01): 300, 450, 600 or 750 ns.
   //
   //  2.  Memory read data arrives on the bus 750 ns (5 T clocks) after the
   //      command/address cycle (Figure 5-28).  A microinstruction that
   //      waits for a memory read (MEM WAIT) does not complete until then.
   //      The KS10 cache is not modelled, so cache hits are slower than on
   //      a real KS10.
   //
   //  IO cycles (ksINH) and fast shifts are not slowed down: IO devices can
   //  have side effects on repeated accesses, and the KS10 fast shifts at
   //  the full T clock rate.
   //
   //  ksINH is asserted for as long as the VMA holds an IO address, not just
   //  while the IO request is on the bus.  The WRU request is cut off by
   //  bus.v one clock into the STRTIO microinstruction (addr3666).  When
   //  STRTIO was stretched the VMA still held the WRU flags, so a second
   //  WRU request went out and timed out, and the timeout let the vector
   //  cycle's MEM READ finish before the vector arrived (T0 = 0, DSDZA
   //  "WRONG VECTOR").  The IO, WRU and vector microcode therefore runs
   //  exactly as it does at full speed.
   //
   //  The memory acknowledges and keeps its read data valid for as long as
   //  the CPU request is held, so stretching a microinstruction is safe on a
   //  memory cycle.
   //
   //  The interval timer runs from the clock, not from the clock enables,
   //  so it is not slowed down.
   //
   //  ksSPEED is negated (full speed) at reset.
   //
   // Note:
   //  The T clock tick is made with a fractional N divider (an accumulator),
   //  like the interval timer, so the average tick rate is exact.
   //

`ifndef CLKFRQ
 `define CLKFRQ 12500000
`endif

`define KS10TCLKFRQ 6666667                                 // 6.66 MHz KS10 T clock

   wire [0:31] tclkINC = (2.0**32.0) * `KS10TCLKFRQ / `CLKFRQ;

   reg  [0:31] tclkACCUM;
   reg         tclkTICK;

   always @(posedge clk)
     begin
        if (rst)
          {tclkTICK, tclkACCUM} <= 33'b0;
        else
          {tclkTICK, tclkACCUM} <= {1'b0, tclkACCUM} + {1'b0, tclkINC};
     end

   //
   // T clocks since this microinstruction started (saturates at 7)
   //

   reg  [0:2] uTICKS;

   always @(posedge clk)
     begin
        if (rst)
          uTICKS <= 0;
        else if (clkenCR)
          uTICKS <= tclkTICK ? 3'd1 : 3'd0;
        else if (tclkTICK & (uTICKS != 7))
          uTICKS <= uTICKS + 1'b1;
     end

   //
   // T clocks since the last memory cycle started (saturates at 7).  A
   // memory cycle starts when a MEM CYCLE microinstruction completes.
   //

   wire memSTART = ((`cromMEM_CYCLE & `cromMEM_WAIT) |
                    (`cromMEM_CYCLE & `cromMEM_BWRITE & `dromCOND_FUNC));

   wire memWAITUI = ((`cromMEM_CYCLE & `cromMEM_WAIT) |
                     (`cromSPEC_EN_10 & (`cromSPEC_SEL == `cromSPEC_SEL_MEMWAIT)));

   reg  [0:2] memTICKS;

   always @(posedge clk)
     begin
        if (rst)
          memTICKS <= 0;
        else if (clkenCR & memSTART)
          memTICKS <= tclkTICK ? 3'd1 : 3'd0;
        else if (tclkTICK & (memTICKS != 7))
          memTICKS <= memTICKS + 1'b1;
     end

   //
   // Stall until the microinstruction has used 2+T T clocks and, on a
   // microinstruction that waits for a memory read, until the read data
   // would have arrived.
   //
   // Never stall in reset.  The microsequencer only loads microword 0 when
   // it is clock enabled, and uTICKS is held at zero in reset.  If the
   // speed bit is already set when the console resets the CPU, the
   // microinstruction register would keep the old microword (for example
   // a return from the halt loop) and run it from an empty stack when
   // reset is released.
   //

   wire [0:3] uNEED  = 4'd2 + {1'b0, `cromT};
   wire       uSHORT = ({1'b0, uTICKS} < uNEED);
   wire       mSHORT = memWAITUI & ksREAD & (memTICKS < 3'd5);
   wire       slowWAIT = ksSPEED & !rst & !ksINH & !`cromMULTISHIFT & (uSHORT | mSHORT);

   //
   // Clock enables
   //
   // Details
   //  In the KS10, the Control ROM (KS10 CRA/M) and the Data Path (KS10 DPE/M)
   //  are clock enabled independantly.
   //
   // Trace
   //  CSL5/E33
   //  CSL5/E54
   //

   assign clkenCR = !((`cromMULTISHIFT &  feSIGN)                    | busWAIT | slowWAIT);
   assign clkenDP = !((`cromMULTISHIFT & !feSIGN) | (done & clkenCR) | busWAIT | slowWAIT);

   //
   // KS10 speed stretch
   //
   // Details
   //  The RAMFILE is not clock enabled by clkenDP.  It writes on every clock
   //  that does not page fail, which is harmless at full speed because the
   //  write data is stable.  When a microinstruction is stretched, an
   //  interrupt page fail can arrive part way through it.  The AC would
   //  then be written on the early clocks even though the page fail
   //  inhibits the microinstruction, and the restarted instruction runs
   //  with a changed AC (DSKDA "ERROR MUUO" at KS10 speed: AC0 lost).
   //  ksWAIT holds off the RAMFILE until the last clock of the stretch.
   //

   assign ksWAIT = slowWAIT;

endmodule
