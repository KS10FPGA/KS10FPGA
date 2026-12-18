////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   MT Maintenance Register (MTMR)
//
// File
//   mtmr.v
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2021-2022 Rob Doyle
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

`timescale 1ns/1ps
`default_nettype none

`include "mtmr.vh"

module MTMR (
      input  wire          clk,                 // Clock
      input  wire          rst,                 // Reset
      input  wire          mtINIT,              // Massbus init or drive clear
      input  wire  [35: 0] mtDATAI,             // RH Data In
      input  wire          mtWRMR,              // Write to MR
      input  wire          mtGO,                // GO
      input  wire  [ 8: 0] mtMDF,               // Maintenance data field
      input  wire          mtTOGMC,             // Toggle MC (WRP0 and WRP4)
      output wire          mtFRMSTB,            // Maintenance frame strobe (MC asserted)
      output logic [ 8: 0] mtFRMDAT,            // Maintenance frame {data[7:0], parity}
      output logic [15: 0] mtMR                 // mtMR Output
   );

   //
   // MTMR Maintenance frame
   //
   // The formatter read wrap-around (WRP3) takes tape frames from the
   // Maintenance Data Field instead of from the slave.  The program writes
   // each frame to MTMR twice.  The first write asserts MC and the second
   // write negates it.  The frame is strobed once, when MC is asserted.
   //
   // MTMR[15:8] is the Frame Data and MTMR[7] is the Frame Parity.
   //
   // The write wrap-arounds (WRP1 and WRP2) use the same strobe to step the
   // write data.  The program reads each frame from the Maintenance Data Field.
   //
   // The global write wrap-arounds (WRP0 and WRP4) run at the data rate.  The
   // program doesn't write MTMR, so MTCTRL toggles MC when it presents a frame.
   //
   // See DSTUA TST14-TST27 ($WRP3 and $TOGMC) and TST30-TST45 ($WRP2
   // and $WRP1).
   //

   always_ff @(posedge clk)
     begin
        if (rst | mtINIT)
          mtFRMDAT <= 0;
        else if (mtWRMR)
          mtFRMDAT <= `mtMR_MDF(mtDATAI);
     end

   //
   // MTMR SWC Clock (BPICLK)
   //
   // The SWC clock runs at 6250 Hz: a period of 160 us.  DSTUA TST104 times it
   // and requires 155 to 165 us for a TU77.  Each half period is mrSWCNUM+1
   // clock cycles.
   //

   logic             mrSWC;
   logic      [10:0] mrSWCDIV;
   localparam [10:0] mrSWCNUM = (0.0000800 * `CLKFRQ) - 1;     // 80 us

   always_ff @(posedge clk)
     begin
        if (rst)
          begin
             mrSWC <= 0;
             mrSWCDIV <= mrSWCNUM;
          end
        else if (mrSWCDIV == 0)
          begin
             mrSWC <= !mrSWC;
             mrSWCDIV <=  mrSWCNUM;
          end
        else
          mrSWCDIV <= mrSWCDIV - 1'b1;
     end

   //
   // MTMR Maintenance Clock (MC)
   //
   // This is careful that the mtMC does not double-clock on write pulses that
   // are not a single clock wide.
   //
   // Trace:
   //  M8905/MR5/E19
   //  M8905/MR5/E31
   //  M8905/MR5/E34
   //  M8905/MR5/E35
   //
   
   logic [3:0] mrMOP;
   logic       mrMC;
   logic [2:0] wrDLY;
   wire        toggle = ((mtTOGMC                     & (mrMOP == `mtMROP_WRP0)) |
                         (mtGO & wrDLY[2] & !wrDLY[1] & (mrMOP == `mtMROP_WRP1)) |
                         (mtGO & wrDLY[2] & !wrDLY[1] & (mrMOP == `mtMROP_WRP2)) |
                         (mtGO & wrDLY[2] & !wrDLY[1] & (mrMOP == `mtMROP_WRP3)) |
                         (mtTOGMC                     & (mrMOP == `mtMROP_WRP4)));

   always_ff @(posedge clk)
     begin
        if (rst | mtINIT)
          begin
             mrMC  <= 0;
             wrDLY <= 3'b0;
          end
        else
          begin
             if (toggle)
               mrMC <= !mrMC;
             wrDLY[2:0] <= {wrDLY[1:0], mtWRMR};
          end
     end

   //
   // MTMR Maintenance Opcode (MOP)
   //
   // Trace:
   //  M8905/MR5/E25
   //  M8905/MR5/E38
   //

   always_ff @(posedge clk)
     begin
        if (rst | mtINIT)
          mrMOP <= 0;
        else if (mtWRMR)
          mrMOP <= `mtMR_MOP(mtDATAI);
     end

   assign mtFRMSTB = (((mrMOP == `mtMROP_WRP1) & toggle & !mrMC) |
                      ((mrMOP == `mtMROP_WRP2) & toggle & !mrMC) |
                      ((mrMOP == `mtMROP_WRP3) & toggle & !mrMC));
   
   //
   // MTMR Maintenance Mode (MM)
   //
   // Trace:
   //  M8905/MR5/E25
   //

   logic mrMM;

   always_ff @(posedge clk)
     begin
        if (rst | mtINIT)
          mrMM <= 0;
        else if (mtWRMR)
          mrMM <= `mtMR_MM(mtDATAI);
     end

   //
   // Build MR Register
   //

   assign mtMR = {mtMDF, mrSWC, mrMC, mrMOP, mrMM};

endmodule
