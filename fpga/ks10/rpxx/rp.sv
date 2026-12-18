////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   RP Disk
//
// Details
//
// Notes
//   Regarding endian-ness:
//     The KS10 backplane bus is 36-bit big-endian and uses [0:35] notation.
//     The IO Device are 36-bit little-endian (after Unibus) and uses [35:0]
//     notation.
//
//     Whereas the 'Unibus' is 18-bit data and 16-bit address, I've implemented
//     the IO bus as 36-bit address and 36-bit data just to keep things simple.
//
// File
//   rp.sv
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2012-2022 Rob Doyle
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

`include "rpds.vh"
`include "rpof.vh"

module RP (
      massbus.slave        massbus,                     // Massbus interface
      rpcslbus.rp          rpCSLDATA,                   // CSL data
      input  wire          SD_MISO,                     // SD Data In
      output logic         SD_MOSI,                     // SD Data Out
      output logic         SD_SCLK,                     // SD Clock
      output logic         SD_SS_N,                     // SD Slave Select
      output logic [ 7: 0] rpLEDS                       // Drive activity LEDs
   );

   //
   // Bus interface
   //

   logic clk;
   logic rst;
   assign clk = massbus.clk;
   assign rst = massbus.rst;

   //
   // SD Signals
   //

   logic [ 2: 0] rpSDOP [7:0];                          // SD operation
   logic [20: 0] rpSDLSA[7:0];                          // SD Linear sector address
   logic [ 7: 0] rpSDREQ;                               // RP requests the SD
   logic [ 7: 0] rpSDACK;                               // SD acknowledges the RP
   logic [ 2: 0] rpSCAN;                                // Current RP accessing SD
   logic         rpREADOP;                              // Read operation
   logic         rpINCSECT;                             // Increment Sector

   //
   // Maintenance mode DMA (diagnostic mode data transfers)
   //

   logic [ 7: 0] rpMREQO;                               // Maintenance DMA request
   logic [ 7: 0] rpMINCBA;                              // Maintenance increment BA
   logic [ 7: 0] rpMINCWC;                              // Maintenance increment WC
   logic         sdREQO;                                // SD DMA request
   logic         sdINCBA;                               // SD increment BA
   logic         sdINCWC;                               // SD increment WC
   logic [ 7: 0] rpMNPRO;                               // Maintenance DMA writes memory
   logic [ 0:35] rpMDATAO[0:7];                         // Maintenance DMA data
   logic [ 0:35] sdDATAO;                               // SD DMA data

   //
   // Registers
   //

   logic [15: 0] rpDS[0:7];
   logic [15: 0] rpER1[0:7];
   logic [15: 0] rpMR[0:7];
   logic [15: 0] rpDA[0:7];
   logic [15: 0] rpDT[0:7];
   logic [15: 0] rpLA[0:7];
   logic [15: 0] rpSN[0:7];
   logic [15: 0] rpOF[0:7];
   logic [15: 0] rpDC[0:7];
   logic [15: 0] rpCC[0:7];
   logic [15: 0] rpER2[0:7];
   logic [15: 0] rpER3[0:7];
   logic [15: 0] rpEC1[0:7];
   logic [15: 0] rpEC2[0:7];

   //
   // Generate an array of disk drives
   //

   generate

      genvar i;

      for (i = 0; i < 8; i = i + 1)

        begin : uRPXX

           RPXX #(
              .rpDRVTYP  (`getTYPE(i)),
              .rpDRVSN   (`getSN(i))
           )
           uRPXX (
              .clk       (clk),
              .rst       (rst),
              .rpNUM     (i[2:0]),
              .rpMOL     (rpCSLDATA.rpMOL[i]),
              .rpWRL     (rpCSLDATA.rpWRL[i]),
              .rpDPR     (rpCSLDATA.rpDPR[i]),
              .devDATAI  (massbus.mbDATAI),
              .rpINIT    (massbus.mbINIT),
              .rpPAT     (massbus.mbPAT),
              .rpUNIT    (massbus.mbUNIT),
              .rpREAD    (massbus.mbREAD),
              .rpWRITE   (massbus.mbWRITE),
              .rpREGSEL  (massbus.mbREGSEL),
              .rpFUN     (massbus.mbFUN),
              .rpFUNGO   (massbus.mbGO),
              .rpDS      (rpDS[i]),
              .rpER1     (rpER1[i]),
              .rpMR      (rpMR[i]),
              .rpDA      (rpDA[i]),
              .rpDT      (rpDT[i]),
              .rpLA      (rpLA[i]),
              .rpSN      (rpSN[i]),
              .rpOF      (rpOF[i]),
              .rpDC      (rpDC[i]),
              .rpCC      (rpCC[i]),
              .rpER2     (rpER2[i]),
              .rpER3     (rpER3[i]),
              .rpEC1     (rpEC1[i]),
              .rpEC2     (rpEC2[i]),
              .rpSDOP    (rpSDOP[i]),
              .rpSDREQ   (rpSDREQ[i]),
              .rpSDACK   (rpSDACK[i]),
              .rpSDLSA   (rpSDLSA[i]),
              .rpACTIVE  (rpLEDS[i]),
              .rpINCRSECT(rpINCSECT),
              .rpWCZ     (massbus.mbWCZ),
              .rpMREQO   (rpMREQO[i]),
              .rpMACKI   (massbus.mbACKI & rpMREQO[i]),
              .rpMINCBA  (rpMINCBA[i]),
              .rpMINCWC  (rpMINCWC[i]),
              .rpMNPRO   (rpMNPRO[i]),
              .rpMDATAO  (rpMDATAO[i])
           );

        end

   endgenerate

   //
   // Multiplex registers back to RH11
   //

   always_comb
     begin
        case (massbus.mbREGSEL)
          5'o01: massbus.mbREGDAT = rpDS[massbus.mbUNIT];
          5'o02: massbus.mbREGDAT = rpER1[massbus.mbUNIT];
          5'o03: massbus.mbREGDAT = rpMR[massbus.mbUNIT];
          5'o05: massbus.mbREGDAT = rpDA[massbus.mbUNIT];
          5'o06: massbus.mbREGDAT = rpDT[massbus.mbUNIT];
          5'o07: massbus.mbREGDAT = rpLA[massbus.mbUNIT];
          5'o10: massbus.mbREGDAT = rpSN[massbus.mbUNIT];
          5'o11: massbus.mbREGDAT = rpOF[massbus.mbUNIT];
          5'o12: massbus.mbREGDAT = rpDC[massbus.mbUNIT];
          5'o13: massbus.mbREGDAT = rpCC[massbus.mbUNIT];
          5'o14: massbus.mbREGDAT = rpER2[massbus.mbUNIT];
          5'o15: massbus.mbREGDAT = rpER3[massbus.mbUNIT];
          5'o16: massbus.mbREGDAT = rpEC1[massbus.mbUNIT];
          5'o17: massbus.mbREGDAT = rpEC2[massbus.mbUNIT];
          default: massbus.mbREGDAT = 16'b0;
        endcase
     end

   assign massbus.mbREGACK = (massbus.mbREGSEL <= 5'o17);

   //
   // Sector headers
   //
   //  The SD Card image does not store sector headers so Read Header and
   //  Data makes them from the current sector address of the drive that is
   //  using the SD Card.  The 36-bit layout is the same as DSRMB uses:
   //
   //   Word 1: LH = FMT22 (010000) | cylinder, RH = track << 8 | sector
   //   Word 2: LH = key field 1, RH = key field 2 (zero)
   //
   //  The key field holds the serial number of the drive that formatted
   //  the pack.  This drive's serial number is used.
   //

   wire [ 0:35] rpSDHDR1 = {2'b0, 3'b0, `rpOF_FMT22(rpOF[rpSCAN]), 2'b0, rpDC[rpSCAN][9:0],
                            2'b0, rpDA[rpSCAN]};
   wire [ 0:35] rpSDHDR2 = {2'b0, rpSN[rpSCAN], 18'b0};

   //
   //  The RM03 header is two 16-bit words (one 36-bit word); it has no key
   //  words.  The RP04/05/06 header has two more key words (two 36-bit words).
   //

   wire         rpSDHDRONE = (`getTYPE(rpSCAN) == `rpRM03);

   //
   // SD Controller
   //

   SD uSD (
      .clk        (clk),
      .rst        (rst),
      .clr        (massbus.mbINIT),
`ifndef SYNTHESIS
      .file       (massbus.file),
`endif
      .SD_MISO    (SD_MISO),
      .SD_MOSI    (SD_MOSI),
      .SD_SCLK    (SD_SCLK),
      .SD_SS_N    (SD_SS_N),
      // Device interface
      .devDATAI   (massbus.mbDATAI),
      .devDATAO   (sdDATAO),
      .devREQO    (sdREQO),
      .devACKI    (massbus.mbACKI),
      // RH11 interfaces
      .rhWCZ      (massbus.mbWCZ),
      // RPXX interface
      .rpSDOP     (rpSDOP[rpSCAN]),
      .rpSDLSA    (rpSDLSA[rpSCAN]),
      .rpSDHDR1   (rpSDHDR1),
      .rpSDHDR2   (rpSDHDR2),
      .rpSDHDRONE (rpSDHDRONE),
      .rpSDREQ    (rpSDREQ),
      .rpSDACK    (rpSDACK),
      // SD Output
      .sdINCWC    (sdINCWC),
      .sdINCBA    (sdINCBA),
      .sdSETWCE   (massbus.mbWCE),
      .sdINCSECT  (rpINCSECT),
      .sdREADOP   (rpREADOP),
      .sdSCAN     (rpSCAN),
      .sdDEBUG    (rpCSLDATA.rpDEBUG)
   );

   //
   // NPR Direction
   //

   assign massbus.mbNPRO = (|rpMREQO) ? (|(rpMNPRO & rpMREQO)) : rpREADOP;

   always_comb
     begin
        massbus.mbDATAO = sdDATAO;
        for (int j = 0; j < 8; j++)
          if (rpMREQO[j])
            massbus.mbDATAO = rpMDATAO[j];
     end

   //
   // DMA requests.  A drive in diagnostic mode does its own (slow) data
   // transfers; the SD Card is idle while it does.
   //

   assign massbus.mbREQO  = sdREQO  | (|rpMREQO);
   assign massbus.mbINCBA = sdINCBA | (|rpMINCBA);
   assign massbus.mbINCWC = sdINCWC | (|rpMINCWC);

   //
   // Attention
   //

   assign massbus.mbATA[0] = `rpDS_ATA(rpDS[0]);
   assign massbus.mbATA[1] = `rpDS_ATA(rpDS[1]);
   assign massbus.mbATA[2] = `rpDS_ATA(rpDS[2]);
   assign massbus.mbATA[3] = `rpDS_ATA(rpDS[3]);
   assign massbus.mbATA[4] = `rpDS_ATA(rpDS[4]);
   assign massbus.mbATA[5] = `rpDS_ATA(rpDS[5]);
   assign massbus.mbATA[6] = `rpDS_ATA(rpDS[6]);
   assign massbus.mbATA[7] = `rpDS_ATA(rpDS[7]);

   //
   // Drive Present (RPDS[DPR])
   //

   assign massbus.mbDPR    = `rpDS_DPR(rpDS[massbus.mbUNIT]);

   //
   // Drive Ready (RPDS[DRY])
   //

   assign massbus.mbDRY    = `rpDS_DRY(rpDS[massbus.mbUNIT]);

   //
   // Drive Ready for each unit.  The RH11 uses this to see the end of a data
   // transfer when another unit is selected.
   //

   assign massbus.mbDRYA[0] = `rpDS_DRY(rpDS[0]);
   assign massbus.mbDRYA[1] = `rpDS_DRY(rpDS[1]);
   assign massbus.mbDRYA[2] = `rpDS_DRY(rpDS[2]);
   assign massbus.mbDRYA[3] = `rpDS_DRY(rpDS[3]);
   assign massbus.mbDRYA[4] = `rpDS_DRY(rpDS[4]);
   assign massbus.mbDRYA[5] = `rpDS_DRY(rpDS[5]);
   assign massbus.mbDRYA[6] = `rpDS_DRY(rpDS[6]);
   assign massbus.mbDRYA[7] = `rpDS_DRY(rpDS[7]);

   //
   // Composite Error for each unit.  The RH11 uses this to see a drive
   // exception during a data transfer.
   //

   assign massbus.mbERRA[0] = `rpDS_ERR(rpDS[0]);
   assign massbus.mbERRA[1] = `rpDS_ERR(rpDS[1]);
   assign massbus.mbERRA[2] = `rpDS_ERR(rpDS[2]);
   assign massbus.mbERRA[3] = `rpDS_ERR(rpDS[3]);
   assign massbus.mbERRA[4] = `rpDS_ERR(rpDS[4]);
   assign massbus.mbERRA[5] = `rpDS_ERR(rpDS[5]);
   assign massbus.mbERRA[6] = `rpDS_ERR(rpDS[6]);
   assign massbus.mbERRA[7] = `rpDS_ERR(rpDS[7]);

   //
   // Drive Available (MTCS1[DVA])
   //

   assign massbus.mbDVA    = 1;

   //
   // Parity Tests from RP
   //

   assign massbus.mbCPE = 0;
   assign massbus.mbDPE = 0;

   //
   // ACLO
   //

   assign massbus.mbACLO = 0;

   //
   // mtDECBA
   //
   // No reverse operations on a disk drive
   //

   assign massbus.mbDECBA = 0;

endmodule
