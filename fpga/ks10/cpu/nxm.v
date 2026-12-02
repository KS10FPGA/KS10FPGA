////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   Non-existent Memory
//
// File
//   nxm.v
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

`include "bus.vh"

module NXM (
      input  wire         clk,          // Clock
      input  wire         rst,          // Reset
      input  wire [ 0:35] cpuADDRO,     // Bus Address
      input  wire         cpuREQO,      // Bus Request
      input  wire         cpuGNT,       // Bus Grant
      input  wire         cpuACKI,      // Bus Acknowledge
      output wire         memWAIT,      // Wait for Memory
      output wire         nxmINTR,      // Non-existant Memory Interrupt
      output wire         nxmERR        // Non-existant Memory Page Fail
   );

   //
   // Bus Flags
   //

   wire busIO  = `busIO(cpuADDRO);
   wire memREQ = !busIO & cpuREQO;

   //
   // Bus Monitor
   //
   // Details
   //  Wait for Bus ACK on memory accesses.  The memory acknowledges in the
   //  same clock that the CPU has the bus, so a memory cycle that has had
   //  the bus for tDONE clocks without an acknowledge is to non-existent
   //  memory.  This happens only when the console limits memory to 512K
   //  words (see mem.sv).
   //
   //  The CPU holds its bus request until the VMA is loaded again, so the
   //  timeout only counts clocks when the CPU has the bus (a UBA DMA cycle
   //  can hold the bus for a long time) and it runs once per cycle.  When
   //  it expires:
   //
   //   - nxmINTR sets the APR NXM flag (one clock).
   //   - the CPU stops waiting for the memory (memWAIT).
   //   - nxmERR asks for an NXM page fail on the MEM WAIT (disp_pf.v).
   //
   //  The NXM state clears when the cycle ends (the page fail drops the
   //  request) or when a later cycle is acknowledged.
   //
   //  Previously the timeout reloaded for as long as the request was held,
   //  so an unacknowledged memory cycle hung the CPU.
   //

   localparam [0:3] tDONE = 15;
   reg        [0:3] timeout;
   reg              nxmDONE;

   wire nxmSET = memREQ & cpuGNT & !cpuACKI & !nxmDONE & (timeout == tDONE);

   always @(posedge clk)
     begin
        if (rst)
          begin
             timeout <= 0;
             nxmDONE <= 0;
          end
        else if (!memREQ | cpuACKI)
          begin
             timeout <= 0;
             nxmDONE <= 0;
          end
        else if (nxmSET)
          nxmDONE <= 1;
        else if (cpuGNT & !nxmDONE)
          timeout <= timeout + 1'b1;
     end

   assign memWAIT = memREQ & !cpuACKI & !nxmDONE;
   assign nxmINTR = nxmSET;
   assign nxmERR  = nxmDONE;

   //
   // Print NXM in simulation
   //

`ifndef SYNTHESIS

   always @(posedge clk)
     begin
        if (nxmINTR)
          begin
             $display("[%11.3f] CPU: Unacknowledged memory cycle.  Addr = %012o",
                      $time/1.0e3, cpuADDRO);
          end
     end

`endif

endmodule
