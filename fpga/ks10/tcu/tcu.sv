////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   TCU150
//
// Details
//   The information used to design the TCU150 was obtained from the following
//   Digital Pathways docmument:
//
//   http://bitsavers/pdf/digitalPathways/tcu-150.pdf
//
// Notes
//   Regarding endian-ness:
//
//   The KS10 backplane bus is 36-bit big-endian and uses [0:35] notation.
//   The IO Device are 36-bit little-endian (after Unibus) and uses [35:0]
//   notation.
//
//   Whereas the 'Unibus' is 18-bit data and 16-bit address, I've implemented
//   the IO bus as 36-bit address and 36-bit data just to keep things simple.
//
// File
//   tcu.sv
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2026 Rob Doyle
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

`include "tcu.vh"
`include "../uba/ubabus.vh"

module TCU (
      unibus.device unibus                                      // Unibus connection
   );

   //
   // Programmable addresses
   //

   parameter  [14:17] tcuDEV   = `tcuDEV;                       // TCU device
   parameter  [18:35] tcuADDR  = `tcuADDR;                      // UBE Base Address

   //
   // Registger offsets
   //

   localparam [18:35] yymmddADDR = tcuADDR + `yymmddOFFSET;     // YMD Offset
   localparam [18:35] hhmmADDR   = tcuADDR + `hhmmOFFSET;       // HM Offset
   localparam [18:35] ssADDR     = tcuADDR + `ssOFFSET;         // S Offset
   localparam [18:35] statADDR   = tcuADDR + `stateOFFSET;      // Stat Offset

   //
   // Device Address and Flags
   //

   wire         devREAD   = `devREAD(unibus.devADDRI);          // Read Cycle
   wire         devWRITE  = `devWRITE(unibus.devADDRI);         // Write Cycle
   wire         devPHYS   = `devPHYS(unibus.devADDRI);          // Physical reference
   wire         devIO     = `devIO(unibus.devADDRI);            // IO Cycle
   wire         devWRU    = `devWRU(unibus.devADDRI);           // WRU Cycle
   wire         devVECT   = `devVECT(unibus.devADDRI);          // Read interrupt vector
   wire [14:17] devDEV    = `devDEV(unibus.devADDRI);           // Device Number
   wire [18:35] devADDR   = `devADDR(unibus.devADDRI);          // Device Address

   //
   // Read/Write Decoding
   //

   wire         tcuREAD     = unibus.devREQI & devREAD  & devIO & devPHYS & !devWRU & !devVECT & (devDEV == tcuDEV);
   wire         tcuWRITE    = unibus.devREQI & devWRITE & devIO & devPHYS & !devWRU & !devVECT & (devDEV == tcuDEV);

   wire         yymmddREAD  = tcuREAD  & (devADDR == yymmddADDR);
   wire         yymmddWRITE = tcuWRITE & (devADDR == yymmddADDR);

   wire         hhmmREAD    = tcuREAD  & (devADDR == hhmmADDR);
   wire         hhmmWRITE   = tcuWRITE & (devADDR == hhmmADDR);

   wire         ssREAD      = tcuREAD  & (devADDR == ssADDR);
   wire         ssWRITE     = tcuWRITE & (devADDR == ssADDR);

   wire         statREAD    = tcuREAD  & (devADDR == statADDR);
   wire         statWRITE   = tcuWRITE & (devADDR == statADDR);

   //
   // Unibus Interface
   //

   wire         clk = unibus.clk;
   wire         rst = unibus.rst;
   wire [35: 0] tcuDATAI = unibus.devDATAI[0:35];

   //
   // Time and date registers
   //
   // The register formats are those of the TCU-150 (and of the TCU emulation
   // in SIMH, pdp10_tim.c):
   //
   //   YMD (760770): year [15:9] (years since 1900), month [8:5] (1-12),
   //                 day [4:0] (1-31)
   //   HM  (760772): hour [12:8] (0-23), minute [5:0] (0-59)
   //   S   (760774): second [5:0] (0-59)
   //   STAT(760776): bit 7, ready (always set)
   //
   //   The TCU-150 handles month lengths and leap years in hardware.  Within
   //   the 7-bit year (1900-2027) a year is a leap year when it is divisible
   //   by 4, except 1900.
   //

   logic [ 6:0] year;                                           // Years since 1900
   logic [ 3:0] month;                                          // 1-12
   logic [ 4:0] day;                                            // 1-31
   logic [ 4:0] hours;                                          // 0-23
   logic [ 5:0] minutes;                                        // 0-59
   logic [ 5:0] seconds;                                        // 0-59

   //
   // Days in the current month
   //

   wire leap = (year[1:0] == 2'd0) & (year != 7'd0);

   logic [4:0] lastday;
   always_comb
     begin
        case (month)
          4'd2:    lastday = leap ? 5'd29 : 5'd28;
          4'd4,
          4'd6,
          4'd9,
          4'd11:   lastday = 5'd30;
          default: lastday = 5'd31;
        endcase
     end

   //
   // One second timebase
   //
   // The counter counts CLKFRQ clocks: CLKFRQ-1 down to 0.
   //

   localparam [23:0] countdiv = 24'(`CLKFRQ - 1);
   logic      [23:0] count;
   wire              tick = (count == 24'd0);

   //
   // Clock
   //
   // All the carries happen on the same clock as the seconds tick, so no
   // carry flag can be left set.  The comparisons use >= so that a value
   // written out of range still rolls over.  A write to a register takes
   // priority over the tick (the last assignment wins), and a write to the
   // seconds restarts the second.
   //

   always_ff @(posedge clk)
     begin
        if (rst)
          begin
             count   <= countdiv;
             seconds <= 0;
             minutes <= 0;
             hours   <= 0;
             day     <= 5'd1;
             month   <= 4'd1;
             year    <= 0;
          end
        else
          begin
             count <= tick ? countdiv : count - 1'b1;
             if (tick)
               begin
                  if (seconds < 6'd59)
                    seconds <= seconds + 1'b1;
                  else
                    begin
                       seconds <= 0;
                       if (minutes < 6'd59)
                         minutes <= minutes + 1'b1;
                       else
                         begin
                            minutes <= 0;
                            if (hours < 5'd23)
                              hours <= hours + 1'b1;
                            else
                              begin
                                 hours <= 0;
                                 if (day < lastday)
                                   day <= day + 1'b1;
                                 else
                                   begin
                                      day <= 5'd1;
                                      if (month < 4'd12)
                                        month <= month + 1'b1;
                                      else
                                        begin
                                           month <= 4'd1;
                                           year  <= year + 1'b1;
                                        end
                                   end
                              end
                         end
                    end
               end

             if (ssWRITE)
               begin
                  seconds <= tcuDATAI[5:0];
                  count   <= countdiv;
               end

             if (hhmmWRITE)
               begin
                  hours   <= tcuDATAI[12:8];
                  minutes <= tcuDATAI[ 5:0];
               end

             if (yymmddWRITE)
               begin
                  year  <= tcuDATAI[15:9];
                  month <= tcuDATAI[ 8:5];
                  day   <= tcuDATAI[ 4:0];
               end

          end
     end

   //
   // Bus Mux
   // Writes must be acknowledged also.
   //

   always_comb
     begin
        unibus.devDATAO = 0;
        unibus.devACKO  = yymmddWRITE | hhmmWRITE | ssWRITE | statWRITE;
        if (yymmddREAD)
          begin
             unibus.devDATAO = {20'b0, year, month, day};
             unibus.devACKO  = 1;
          end
        if (hhmmREAD)
          begin
             unibus.devDATAO = {20'b0, 3'b0, hours, 2'b0, minutes};
             unibus.devACKO  = 1;
          end
        if (ssREAD)
          begin
             unibus.devDATAO = {20'b0, 10'b0, seconds};
             unibus.devACKO  = 1;
          end
        if (statREAD)
          begin
             unibus.devDATAO = {20'b0, 8'b0, 1'b1, 7'b0};
             unibus.devACKO  = 1;
          end
     end

   //
   // Tie off UBA Bus
   //

   assign unibus.devACLO  = 0;
   assign unibus.devREQO  = 0;
   assign unibus.devADDRO = 36'b0;
   assign unibus.devINTRO = 4'b0;

endmodule
