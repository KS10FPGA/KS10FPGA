////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   RPxx State Machine
//
// File
//   rpctrl.v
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

`include "rpda.vh"
`include "rpla.vh"
`include "rpmr.vh"
`include "rpcc.vh"
`include "rpdc.vh"
`include "rpcs1.vh"
`include "rphcrc.vh"
`include "sd/sd.vh"

//
// Simulate seek accurately
//

`ifdef RPXX_SIMSEEK
 `define simSEEK 1'b1
`else
 `define simSEEK 1'b0
`endif

//
// Simulate search accurately
//

`ifdef RPXX_SIMSEARCH
 `define simSEARCH 1'b1
`else
 `define simSEARCH 1'b0
`endif

//
// Simulate diagnostic mode
//

`ifdef RPXX_SIMDMD
 `define simDMD 1'b1
`else
 `define simDMD 1'b0
`endif

module RPCTRL (
      input  wire         clk,                  // Clock
      input  wire         rst,                  // Reset
      input  wire         rpINIT,               // Initialize
      input  wire         rpGO,                 // Go bit
      input  wire [ 5: 1] rpFUN,                // Function
      input  wire [ 9: 0] rpCYLNUM,             // Number of cylinders
      input  wire [ 5: 0] rpSECNUM,             // Number of sectors
      output reg  [15: 0] rpCC,                 // Current cylinder
      input  wire [15: 0] rpDA,                 // Disk address
      input  wire [15: 0] rpDC,                 // Desired cylinder
      input  wire [15: 0] rpLA,                 // Lookahead register
      input  wire         rpDMD,                // Diagnostic Mode
      input  wire         rpDSCK,               // Diagnostic sector clock
      input  wire         rpDCLK,               // Diagnostic clock
      input  wire         rpDIND,               // Diagnostic index pulse
      input  wire         rpDRDD,               // Diagnostic read data
      output reg          rpDWRD,               // Dianostic write data
      input  wire [ 0:35] devDATAI,             // Maintenance DMA data in
      input  wire         rpWCZ,                // RH word count is zero
      output wire         maintREQO,            // Maintenance DMA request
      input  wire         maintACKI,            // Maintenance DMA acknowledge
      output wire         maintINCBA,           // Maintenance increment bus address
      output wire         maintINCWC,           // Maintenance increment word count
      output wire         maintNPRO,            // Maintenance DMA writes memory
      output wire [ 0:35] maintDATAO,           // Maintenance DMA data out
      output reg          rpDFE,                // Data field envelope
      output wire         rpSBD,                // Sync byte detected
      output wire         rpZD,                 // ECC zero detect
      output reg          rpDRY,                // Drive ready
      output reg          rpEBL,                // End of block
      output reg          rpECE,                // ECC envelope
      input  wire         rpECI,                // Error correct inhibit
      input  wire         rpFMT22,              // 22 sector format (16-bit)
      input  wire         rpPAT,                // Parity test
      output reg          rpPIP,                // Positioning-in-progress
      input  wire         rpCLBERR,             // Class B error (abort)
      input  wire         rpSETAOE,             // Set address overflow error
      output reg          rpSETATA,             // Set attention
      output wire         rpSETDCK,             // Set data check error
      output reg          rpSETDTE,             // Set drive timing error
      output wire         rpSETOPI,             // Set operation incomplete
      output reg          rpSETSKI,             // Set seek incomplete
      input  wire         rpSETWLE,             // Set write lock error
      output wire         rpSETHCRC,            // Set header CRC error
      output wire         rpSETHCE,             // Set header compare error
      output wire         rpSETFER,             // Set format error
      output reg          rpADRSTRT,            // Address calculation start
      input  wire         rpADRBUSY,            // Address calculation busy
      output reg  [ 2: 0] rpSDOP,               // SD operation
      output wire         rpSDREQ,              // SD request
      input  wire         rpSDACK,              // SD acknowledge
      output reg          rpACTIVE              // Disk is active
   );

   //
   // Simulation Parameters
   //

   localparam simSEEK   = `simSEEK;             // Simulate seek accurately
   localparam simSEARCH = `simSEARCH;           // Simulate search accurately
   localparam simDMD    = `simDMD;              // Simulate diagnostic mode


   //
   // Seek Delays
   //

   localparam [24:0] OFFDELAY = (0.005000 * `CLKFRQ);   // Offset delay (5 ms)
   localparam [24:0] FIXDELAY = (0.000100 * `CLKFRQ);   // Fixed delay (100 us)
   localparam [24:0] DLY_50MS = (0.050000 * `CLKFRQ);
   localparam [24:0] DLY_45MS = (0.045000 * `CLKFRQ);
   localparam [24:0] DLY_40MS = (0.040000 * `CLKFRQ);
   localparam [24:0] DLY_35MS = (0.035000 * `CLKFRQ);
   localparam [24:0] DLY_30MS = (0.030000 * `CLKFRQ);
   localparam [24:0] DLY_25MS = (0.025000 * `CLKFRQ);
   localparam [24:0] DLY_20MS = (0.020000 * `CLKFRQ);
   localparam [24:0] DLY_15MS = (0.015000 * `CLKFRQ);
   localparam [24:0] DLY_10MS = (0.010000 * `CLKFRQ);
   localparam [24:0] DLY_05MS = (0.005000 * `CLKFRQ);
   localparam [24:0] DLY_10US = (0.000010 * `CLKFRQ);

   //
   // Activity Timer (for LEDs)
   //

   localparam [31:0] ACTTIME  = (0.010000 * `CLKFRQ);   // 0.01 seconds

   //
   // rpDCA
   //

   wire [9:0] rpDCA = `rpDC_DCA(rpDC);

   //
   // rpCCA
   //

   wire [9:0] rpCCA = `rpCC_CCA(rpCC);

   //
   // rpCC value when command completes
   //

   reg [15:0] tmpCC;

   //
   // Head position (cylinder)
   //
   // The head position can be unsynchronized from the DCA/CCA if a seek is
   // performed in maintenance mode: the DCA/CCA moves but the head does not.
   //

   reg [15:0] head_pos;

   //
   // Desired Sector
   //

   wire [5:0] rpSA = `rpDA_SA(rpDA);

   //
   // RPLA Sector
   //

   wire [5:0] rpLAS = `rpLA_LAS(rpLA);

   //
   // Check for RPER3[SKI] error. A  SKI error occurs when you seek off the
   // edge of the disk.
   //
   // Force the disk to recalibrate (zero rpCC) on a SKI error.
   //

   task check_ski;
      begin
         if (simDMD)
           if (rpDCA > rpCCA)
             begin
                if (rpDCA - rpCCA > rpCYLNUM - head_pos)
                  begin
                     tmpCC    <= 0;
                     rpSETSKI <= 1;
                  end
             end
           else
             begin
                if (rpCCA - rpDCA > head_pos)
                  begin
                     tmpCC    <= 0;
                     rpSETSKI <= 1;
                  end
             end
      end
   endtask

   //
   // Function to calculate disk seek delay.  This is psudeo exponential.
   // The RP06 has 815 cyclinders
   //

   function [24:0] seekDELAY;
      input [9:0] newCYL;                       // New Cylinder
      input [9:0] oldCYL;                       // Old Cylinder
      reg   [9:0] diffCYL;                      // Distance between Cylinders
      begin
         if (simSEEK)
           begin
              diffCYL = (newCYL > oldCYL) ? newCYL - oldCYL : oldCYL - newCYL;
              if (diffCYL[9])
                seekDELAY = DLY_50MS;   // 50 ms (more than 512 cylinders away)
              else if (diffCYL[8])
                seekDELAY = DLY_45MS;   // 45 ms (more than 256 cylinders away)
              else if (diffCYL[7])
                seekDELAY = DLY_40MS;   // 40 ms (more than 128 cylinders away)
              else if (diffCYL[6])
                seekDELAY = DLY_35MS;   // 35 ms (more than  64 cylinders away)
              else if (diffCYL[5])
                seekDELAY = DLY_30MS;   // 30 ms (more than  32 cylinders away)
              else if (diffCYL[4])
                seekDELAY = DLY_25MS;   // 25 ms (more than  16 cylinders away)
              else if (diffCYL[3])
                seekDELAY = DLY_20MS;   // 20 ms (more than   8 cylinders away)
              else if (diffCYL[2])
                seekDELAY = DLY_15MS;   // 15 ms (more than   4 cylinders away)
              else if (diffCYL[1])
                seekDELAY = DLY_10MS;   // 10 ms (more than   2 cylinders away)
              else if (diffCYL[0])
                seekDELAY = DLY_05MS;   //  5 ms (more than   1 cylinders away)
              else
                seekDELAY = DLY_10US;   // 10 us (same cylinder)
           end
         else
           begin
              seekDELAY = FIXDELAY;
           end
      end
   endfunction

   //
   // Diagnostic clock.  Triggered on falling edge of maintenance
   // register signal.
   //

`ifdef RPXX_SIMDMD
   wire diag_clken;
   wire diag_clken_p;
   EDGETRIG #(.POSEDGE(1)) MAINTCLKP(clk, rst, 1'b1, rpDCLK, diag_clken_p);
   EDGETRIG #(.POSEDGE(0)) MAINTCLKN(clk, rst, 1'b1, rpDCLK, diag_clken);
`else
// wire diag_clken = 0;
   wire diag_clken_p = 0;
`endif

   //
   // Diagnostic index pulse.  Triggered on falling edge of maintenance
   // register signal.
   //

`ifdef RPXX_SIMDMD
   wire diag_index;
   EDGETRIG #(.POSEDGE(0)) uDIAGIND(clk, rst, 1'b1, rpDIND, diag_index);
`else
   wire diag_index = 0;
`endif

   //
   // State Definition
   //

   localparam [4:0] stateIDLE       =  0,       // Idle
                    stateOFFSET     =  1,       // Offset/center command
                    stateUNLOAD     =  2,       // Unload command
                    stateRECAL      =  3,       // Recalibrate command
                    stateSEEK       =  4,       // Seek
                    stateSEEKSEARCH =  5,       // Seek then search
                    stateSEARCH     =  6,       // Searching for sector
                    stateWRHDR      =  7,       // Diagnostic write pre-header, header, header gap
                    stateWRDATA     =  8,       // Diagnostic write data
                    stateWRECC      =  9,       // Diagnostic write ECC
                    stateWRDATAGAP  = 10,       // Diagnostic write data gap
                    stateRDPREHDR   = 11,       // Diagnostic read pre-header
                    stateRDHDR      = 12,       // Diagnostic read header
                    stateRDHDRGAP   = 13,       // Diagnostic read header gap
                    stateRDDATA     = 14,       // Diagnostic read data
                    stateRDECC      = 15,       // Diagnostic read ECC
                    stateRDFIXECC   = 16,       // Diagnostic fix ECC
                    stateDATA       = 17,       // Non-diagnostic read/write data
                    stateDONE       = 18;       // Done

   //
   // Disk Motion Simlation State Machine
   //

   reg [24: 0] delay;                           // RPxx Delay Simulation
   reg [ 5: 0] bit_cnt;                         // Bit counter (0 - 17)
   reg [ 7: 0] word_cnt;                        // Word counter (0 - 255)
   reg         tmpATA;                          // Do ATA at end
   reg [ 4: 0] state;                           // State

   always @(posedge clk)
     begin

        if (rst | rpINIT)
          begin
             //
             // An INIT that terminates a seek in progress transfers RPDC
             // to RPCC without moving the heads.  DSRPA TEST-270 uses
             // this (a seek hung in maintenance mode, then UBA init +
             // RHCS2[CLR]) to put RPCC out of step with the positioner
             // and expects the next seek to set RPER3[SKI].
             //
             // An INIT with the drive idle leaves RPCC and the heads
             // alone.  TOPS-10 BOOT does a Read-in Preset (RPDC = 0), a
             // UBA init and then a seek for every block.  Copying RPDC to
             // RPCC there would put RPCC at cylinder 0 with the heads
             // elsewhere, and check_ski() would set a false RPER3[SKI]
             // for the next seek beyond LAST_CYL - head_pos ("?No file
             // found on any structure" with SYSTEM.EXE above cylinder
             // 511).
             //
             if (rst | (state != stateIDLE))
               rpCC   <= rpDC;
             rpDFE    <= 0;
             rpDRY    <= 1;
             rpEBL    <= 0;
             rpECE    <= 0;
             rpPIP    <= 0;
             rpSETATA <= 0;
             rpSETSKI <= 0;
             rpSDOP   <= `sdopNOP;
             tmpATA   <= 0;
             tmpCC    <= 0;
             bit_cnt  <= 0;
             word_cnt <= 0;
             delay    <= 0;
             state    <= stateIDLE;
             if (rst)
               head_pos <= 0;
          end
        else
          begin
             rpEBL     <= 0;
             rpADRSTRT <= 0;
             rpSETSKI  <= 0;
             case (state)

               //
               // stateIDLE
               //
               // Look for a function (command) to go process
               //

               stateIDLE:
                 begin
                    rpDRY    <= 1;
                    rpPIP    <= 0;
                    rpSETATA <= 0;
                    tmpATA   <= 0;
                    tmpCC    <= 0;

                    //
                    // Wait for a GO command
                    //

                    if (rpGO)

                      //
                      // Decode Command (Function)
                      //

                      case (rpFUN)

                        //
                        // Unload Command
                        //
                        // On an RPxx disk, the unload command would unload
                        // the heads, spin-down the disk, off-line the
                        // disk, allow the operator to change the disk
                        // pack, on-line the disk, spin-up the disk, and
                        // reload the heads.
                        //

                        `funUNLOAD:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 1;
                             tmpATA <= 1;
                             rpSDOP <= `sdopNOP;
                             delay  <= seekDELAY(0, rpCCA);
                             state  <= stateUNLOAD;
                          end

                        //
                        // Seek Command
                        //
                        // On an RPxx disk, the seek command causes the
                        // heads to move to the cylinder specified by the
                        // RPDC register.
                        //
                        // The disk will not seek to an invalid address.
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funSEEK:
                          begin
                             rpDRY  <= 0;
                             tmpATA <= 1;
                             rpPIP  <= 1;
                             if (rpDCA == rpCCA)
                               state  <= stateDONE;
                             else
                               begin
                                  rpSDOP <= `sdopNOP;
                                  tmpCC  <= rpDC;
                                  delay  <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state  <= stateSEEK;
                               end
                          end

                        //
                        // Recalibrate Command
                        //
                        // The recalibrate command causes the heads to move
                        // to cylinder 0.
                        //

                        `funRECAL:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 1;
                             tmpATA <= 1;
                             rpSDOP <= `sdopNOP;
                             delay  <= seekDELAY(0, rpCCA);
                             state  <= stateRECAL;
                          end

                        //
                        // Search Command
                        //
                        // A search command may have to perform an implied
                        // seek before before performing the search
                        // operation.
                        //
                        // The disk will not seek to an invalid address.
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funSEARCH:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 1;
                             rpSDOP <= `sdopNOP;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Offset Command
                        //
                        // This command would offset the head from the
                        // centerline of the track.
                        //

                        `funOFFSET:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 1;
                             tmpATA <= 1;
                             rpSDOP <= `sdopNOP;
                             if (simSEEK)
                               delay <= (OFFDELAY);
                             else
                               delay <= FIXDELAY;
                             state <= stateOFFSET;
                          end

                        //
                        // Return-to-center command
                        //
                        // This command would return the head to the
                        // centerline of the track.
                        //

                        `funCENTER:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 1;
                             tmpATA <= 1;
                             rpSDOP <= `sdopNOP;
                             if (simSEEK)
                               delay <= (OFFDELAY);
                             else
                               delay <= FIXDELAY;
                             state <= stateOFFSET;
                          end

                        //
                        // Write check data command
                        //
                        // A write check command may have to perform an
                        // implied seek before before performing the write
                        // check operation.
                        //
                        // The disk will not seek to an invalid address.
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funWRCHK:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 0;
                             rpSDOP <= `sdopWRCHK;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Write check header and data command
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funWRCHKH:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 0;
                             rpSDOP <= `sdopWRCHKH;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Write data command
                        //
                        // A write command may have to perform an implied
                        // seek before before performing the write
                        // operation.
                        //
                        // The disk will not seek to an invalid address.
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funWRITE:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 0;
                             rpSDOP <= `sdopWR;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Write header and data command
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funWRITEH:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             rpSDOP <= `sdopWRH;
                             tmpATA <= 0;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Read data command
                        //
                        // A read command may have to perform an implied
                        // seek before before performing the read
                        // operation.
                        //
                        // The disk will not seek to an invalid address.
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funREAD:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 0;
                             rpSDOP <= `sdopRD;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state <= stateSEEKSEARCH;
                               end
                          end

                        //
                        // Read header and data command
                        //
                        // The disk should not seek if DCY = CCY.  This is
                        // tested by DSPRA TST262.
                        //

                        `funREADH:
                          begin
                             rpDRY  <= 0;
                             rpPIP  <= 0;
                             tmpATA <= 0;
                             rpSDOP <= `sdopRDH;
                             rpADRSTRT <= 1;
                             if (rpDCA == rpCCA)
                               begin
                                  delay <= FIXDELAY;
                                  state <= stateSEARCH;
                               end
                             else
                               begin
                                  tmpCC <= rpDC;
                                  delay <= seekDELAY(rpDCA, rpCCA);
                                  check_ski();
                                  state <= stateSEEKSEARCH;
                               end
                          end
                      endcase
                 end

               //
               // stateOFFSET
               //
               // Handle Offset command And Return-to-center command.
               //
               // Heads do not move and RPCC does not change.
               //

               stateOFFSET:
                 begin
                    if (delay == 0)
                      begin
                         if (simDMD & rpDMD)
                           begin
                           end
                         else
                           state <= stateDONE;
                      end
                    else
                      delay <= delay - 1'b1;
                 end

               //
               // stateUNLOAD
               //
               // Simulate timing for
               //  - Unload command
               //
               // FIXME:
               //  This is a NOP
               //

               stateUNLOAD:
                 begin
                    rpCC  <= 0;
                    state <= stateDONE;
                 end

               //
               // stateRECAL
               //
               // Simulate timing for
               //  - Recalibrate command
               //
               // Heads move cylinder zero and RPCC changes to zero
               //

               stateRECAL:
                 begin
                    if (delay == 0)
                      begin
                         if (simDMD & rpDMD)
                           begin
                           end
                         else
                           begin
                              rpCC     <= 0;
                              head_pos <= 0;
                              state    <= stateDONE;
                           end
                      end
                    else
                      delay <= delay - 1'b1;
                 end

               //
               // stateSEEK
               //
               // Simulate seek timing for:
               //  - Seek command
               //
               // These commands are done once the seek is completed
               //
               // The head position does not move in diagnostic mode.
               //

               stateSEEK:
                 begin
                    if (delay == 0)
                      begin
                         if (simDMD & rpDMD)
                           begin
                           end
                         else
                           begin
                              rpCC     <= tmpCC;
                              head_pos <= tmpCC;
                              state    <= stateDONE;
                           end
                      end
                    else
                      delay <= delay - 1'b1;
                 end

               //
               // stateSEEKSEARCH
               //
               // Simulate seek timing for:
               //  - Search command
               //  - Read commands
               //  - Write commands
               //  - Write check commands
               //
               // These commands will do a sector search once the seek has
               // completed.
               //
               // The head position does not move in diagnostic mode.
               //

               stateSEEKSEARCH:
                 begin
                    if (delay == 0)
                      begin
                         if (simDMD & rpDMD)
                           begin
                           end
                         else
                           begin
                              head_pos <= tmpCC;
                              rpCC     <= tmpCC;
                              delay    <= FIXDELAY;
                              state    <= stateSEARCH;
                           end
                      end
                    else
                      delay <= delay - 1'b1;
                 end

               //
               // stateSEARCH
               //
               // Simulate timining for sector search
               //  - Search command
               //  - Read commands
               //  - Write commands
               //  - Write check commands
               //
               // Wait for SD sector address calculation to complete before
               // moving to a data transfer state.
               //

               stateSEARCH:
                 begin
                    bit_cnt  <= 0;
                    word_cnt <= 0;
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      begin
                         if (simDMD & rpDMD)

                           //
                           // In diagnostic mode.
                           //
                           // The search completes when a diagnostic index
                           // pulse is detected.
                           //
                           // The diagnostics only do Read Header and Write
                           // Header operations.  The others probably don't
                           // work.
                           //

                           begin
                              if (diag_index)
                                case (rpSDOP)
                                  `sdopNOP:
                                    state <= stateDONE;
                                  `sdopWRCHKH, `sdopRDH:
                                    state <= stateRDPREHDR;
                                  `sdopWRH:
                                    state <= stateWRHDR;
                                  `sdopWRCHK, `sdopRD:
                                    state <= stateRDDATA;
                                  `sdopWR:
                                    state <= stateWRDATA;
                                endcase
                           end

                         else

                           //
                           // Not in diagnostic mode.
                           //
                           // If accurate search is required for diagnostics
                           // (see DSRPA TEST-302), the search completes
                           // when the sector under the head (visible in
                           // the RPLA register) is the same as the desired
                           // sector.  This is slow but is very accurate.
                           //
                           // If accurate search is not required, the
                           // search completes after a fixed period of
                           // time.  This is much faster but fails some of
                           // the diagnostic tests.
                           //
                           // A Search command (no data transfer) is always
                           // accurate.  DSRPA TEST-302 issues Search
                           // commands and checks that the RPLA register
                           // shows the desired sector when the search
                           // completes.  Data transfers keep the fast
                           // search unless RPXX_SIMSEARCH is defined, so
                           // disk performance is not affected.  A sector
                           // that does not exist never comes round, so
                           // that search also uses the fixed delay.
                           //

                           begin
                              if (((simSEARCH | (rpSDOP == `sdopNOP)) & (rpSA <= rpSECNUM)) ? (rpSA == rpLAS) : (delay == 0))
                                begin
                                   if (rpSDOP == `sdopNOP)
                                     state <= stateDONE;
                                   else if (!rpADRBUSY)
                                     state <= stateDATA;
                                end
                              else
                                delay <= delay - 1'b1;
                           end
                      end
                 end

               //
               // stateWRHDR
               //
               // Write Header (Diagnostic Mode only)
               //
               // The pre-header, header, and header-gap fields are a
               // total of 31 16-bit words (496 bits).  This state
               // transitions to the next state when all of the bits in
               // the header have been written.
               //

`ifdef RPXX_SIMDMD
               stateWRHDR:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (bit_cnt == 15)
                             if (word_cnt == 30)
                               begin
                                  rpDFE    <= 1;
                                  rpECE    <= 0;
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  state    <= stateWRDATA;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateWRDATA
               //
               // Write Data Field (Diagnostic Mode only)
               //
               // The data field is 256 words.  In the data field, the
               // word length can be either 16-bits of 18-bits.
               //

               stateWRDATA:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if ((rpFMT22 & (bit_cnt == 15)) | (bit_cnt == 17))
                             if (word_cnt == 255)
                               begin
                                  rpDFE    <= 0;
                                  rpECE    <= 1;
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  state    <= stateWRECC;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateWRECC
               //
               // Write ECC field (Diagnostic Mode only)
               //
               // The ECC field is two 16-bit words (32 bits).
               //

               stateWRECC:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (bit_cnt == 15)
                             if (word_cnt == 1)
                               begin
                                  rpDFE    <= 0;
                                  rpECE    <= 0;
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  state    <= stateWRDATAGAP;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateWRDATAGAP
               //
               // Diagnostic Mode only
               //
               // The data gap field is one 16-bit word.
               //

               stateWRDATAGAP:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (bit_cnt == 15)
                             begin
                                rpDFE    <= 0;
                                rpECE    <= 0;
                                bit_cnt  <= 0;
                                word_cnt <= 0;
                                state    <= stateDONE;
                             end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateRDPREHDR
               //
               // Read Pre-Header (Diagnostic Mode only)
               //
               // This state just waits unit a pre-header sync is detected.
               //

               stateRDPREHDR:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (rpSBD)
                             begin
                                bit_cnt  <= 0;
                                word_cnt <= 0;
                                state    <= stateRDHDR;
                             end
                           else
                             begin
                                if (bit_cnt == 15)
                                  begin
                                     bit_cnt  <= 0;
                                     word_cnt <= word_cnt + 1'b1;
                                  end
                                else
                                  bit_cnt <= bit_cnt + 1'b1;
                             end
                        end
                 end

               //
               // stateRDHDR
               //
               // Read Header (Diagnostic Mode only)
               //
               // The header data is read in this state.  The header
               // field is 5 16-bit words long.
               //

               stateRDHDR:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (bit_cnt == 15)
                             if (word_cnt == 4)
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  state    <= stateRDHDRGAP;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end
               //
               // stateRDHDRGAP
               //
               // Read Header Gap (Diagnostic Mode only)
               //
               // This state just waits unit a post-header sync is
               // detected.
               //

               stateRDHDRGAP:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (rpSBD)
                             begin
                                rpDFE    <= 1;
                                rpECE    <= 0;
                                bit_cnt  <= 0;
                                word_cnt <= 0;
                                state    <= stateRDDATA;
                             end
                           else
                             begin
                                if (bit_cnt == 15)
                                  begin
                                     bit_cnt  <= 0;
                                     word_cnt <= word_cnt + 1'b1;
                                  end
                                else
                                  bit_cnt <= bit_cnt + 1'b1;
                             end
                        end
                 end

               //
               // Read Data Field (Diagnostic Mode only)
               //
               // The data field is 256 words.  In the data field, the
               // word length can be either 16-bits of 18-bits.
               //

               stateRDDATA:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if ((rpFMT22 & (bit_cnt == 15)) | (bit_cnt == 17))
                             if (word_cnt == 255)
                               begin
                                  rpDFE    <= 0;
                                  rpECE    <= 1;
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  state    <= stateRDECC;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateRDECC
               //
               // Read ECC field (Diagnostic Mode only)
               //
               // The ECC field is two 16-bit words (32 bits).
               //

               stateRDECC:
                 begin
                    if (rpCLBERR)
                      state <= stateDONE;
                    else
                      if (diag_clken)
                        begin
                           if (bit_cnt == 15)
                             if (word_cnt == 1)
                               begin
                                  rpDFE    <= 0;
                                  rpECE    <= 0;
                                  bit_cnt  <= 0;
                                  word_cnt <= 0;
                                  if (rpZD)
                                    state  <= stateDONE;
                                  else
                                    state  <= stateRDFIXECC;
                               end
                             else
                               begin
                                  bit_cnt  <= 0;
                                  word_cnt <= word_cnt + 1'b1;
                               end
                           else
                             bit_cnt <= bit_cnt + 1'b1;
                        end
                 end

               //
               // stateRDFIXECC:
               //
               // Fix data (Diagnostic Mode only)
               //
               // This state fixes ECC errors, if possible.
               //

               stateRDFIXECC:
                 begin
                    state <= stateDONE;
                 end
`endif

               //
               // stateDATA:
               //
               // Read/Write Data to SD Card (Not Diagnostic Mode)
               //
               // Wait for SD to complete Read/Write operaton
               //
               // The controller should abort on a invalid address when it
               // occurs on a mid-transfer seek.  Keep rpCC and the head
               // position updated on mid-transfer seeks.  If head_pos is
               // left behind, the next seek back across the cylinder
               // boundary looks like a seek off the edge of the pack and
               // check_ski() sets a false RPER3[SKI] error (DSRMB OPDTST
               // "SPURIOUS ATTENTION FROM AN ONLINE DRIVE").
               //

               stateDATA:
                 begin
                    if (rpSETAOE | rpSDACK | rpCLBERR)
                      state <= stateDONE;
                    else
                      begin
                         rpCC     <= rpDC;
                         head_pos <= rpDC;
                      end
                 end

               //
               // stateDONE:
               //
               // Update the visible disk state
               //

               stateDONE:
                 begin
                    rpDRY    <= 1;
                    rpEBL    <= 1;
                    rpPIP    <= 0;
                    tmpATA   <= 0;
                    rpSETATA <= tmpATA;
                    rpSDOP   <= `sdopNOP;
                    state    <= stateIDLE;
                 end

               //
               // Everything else
               //

               default:
                 state <= stateIDLE;

             endcase
          end
     end

   //
   // Activity Timer
   //

   reg [31:0] acttimer;

   always @(posedge clk)
     begin
        if (rst)
          begin
             rpACTIVE <= 0;
             acttimer <= 0;
          end
        else
          begin
             if ((rpGO & (rpFUN == `funSEEK  )) |
                 (rpGO & (rpFUN == `funRECAL )) |
                 (rpGO & (rpFUN == `funSEARCH)) |
                 (rpGO & (rpFUN == `funWRCHK )) |
                 (rpGO & (rpFUN == `funWRCHKH)) |
                 (rpGO & (rpFUN == `funWRITE )) |
                 (rpGO & (rpFUN == `funWRITEH)) |
                 (rpGO & (rpFUN == `funREAD  )) |
                 (rpGO & (rpFUN == `funREADH )))
               begin
                  rpACTIVE <= 1;
                  acttimer <= ACTTIME;
               end
             else
               begin
                  if (acttimer == 0)
                    rpACTIVE <= 0;
                  else
                    acttimer <= acttimer - 1'b1;
               end
          end
     end

   //
   // Load data from memory.  Store data to memory
   //

`ifdef NOT_IMPLEMENTED

   localparam [2:0] busIDLE  = 0,
                    busRDREQ = 1,
                    busRDACK = 2,
                    busWRREQ = 3,
                    busWRACK = 4;

   //
   // The first word of a disk write is read from memory during the header.
   // The last word of a disk read is written to memory during the ecc.
   //

   reg rpINCBA;
   reg rpINCWC
   reg rpDEVREQO;
   reg [0:31] tempDATAI;
   reg [2: 0] busState;

   devDATAI
   devDATAO

   always @(posedge clk)
     begin
        if (rst)
          begin
             rpINCBA   <= 0;
             rpINCWC   <= 0;
             rpDEVREQO <= 0;
             busState  <= busIDLE;
          end
        else
          begin
             rpINCBA   <= 0;
             rpINCWC   <= 0;
             rpDEVREQO <= 0;
             case (busState)
               busIDLE:
                 begin
                    if (((state == stateWRHDR ) & (word_cnt == 30) & (bit_cnt == 8)) |
                        ((state == stateWRDATA) & (bit_cnt == 8)))
                      begin
                         rpDEVREQO <= 1;
                         busState  <= busRDREQ;
                      end
                    else (((state == stateRDDATA) & (bit_cnt == 8)) |
                          ((state == stateRDECC ) & (word_cnt == 1) & (bit_cnt == 1)))
                      begin
                         rpDEVREQO <= 1;
                         busState  <= busWRREQ;
                      end
                 end
               busRDREQ:
                 begin
                    if (rpDEVACKI)
                      begin
                         rpINCBA  <= 1;
                         rpINCWC  <= (rhWC != 0);
                         busState <= busRDACK;
                      end
                    else
                      rpDEVREQO <= 1;
                 end
               busRDACK:
                 begin
                 end
               busWRREQ:
                 begin
                    if (rpDEVACKI)
                      begin
                         tempDATA <= devDATAI;
                         state    <= stateWRACK;
                      end
                    else
                      rpDEVREQO <= 1;
                 end
               busWRACK:
                 begin
                 end
             endcase
          end
     end

`endif

   //
   // Maintenance Mode Write Data
   //
   // In diagnostic mode a Write Header and Data (or Write Data) command
   // clocks the sector out one bit at a time on rpDWRD, which the
   // diagnostic reads back from the RPMR register.  The header and data
   // words come from memory over the Massbus, like a real transfer:
   //
   //  - Write Header and Data reads two header words, then the data words.
   //  - Write Data reads only the data words.
   //
   // The words are read ahead of the bit stream (the header words and the
   // first two data words before the data field, then one word ahead) so
   // that a slow DMA never holds up the diagnostic clock.  If the RH word
   // count runs out, the rest of the sector is zero.
   //
   // Each 36-bit word holds two 18-bit halves (18-bit format) or two
   // 16-bit words in bits 2-17 and 20-35 (16-bit format).  The left half
   // goes first.  Each half and each header word is sent LSB first (see
   // DSRPA MCLK2), so bit n of a half is word[17-n] or word[35-n].
   //
   // Trace
   //  DSRPA TEST-331 (floating patterns over the write data path)
   //

`ifdef RPXX_SIMDMD

   reg [ 0:35] mwHDR0;                          // Header word 1
   reg [ 0:35] mwHDR1;                          // Header word 2
   reg [ 0:35] mwDAT0;                          // Data words (even)
   reg [ 0:35] mwDAT1;                          // Data words (odd)
   reg [ 8: 0] mwFCNT;                          // Words fetched (0,1 = header)
   reg         mwSTART;                         // Transfer started
   reg         mwBUSY;                          // DMA in progress
   reg         mwWAIT;                          // Wait for RHWC to update
   reg         mwREQ;                           // DMA request
   reg         mwINCBA;                         // Increment bus address
   reg         mwINCWC;                         // Increment word count

   wire mwACTIVE = simDMD & rpDMD &
                   ((rpSDOP == `sdopWRH) | (rpSDOP == `sdopWR)) &
                   ((state == stateSEARCH) | (state == stateWRHDR) | (state == stateWRDATA));

   //
   // Fetch up to the next data word.  Fetch count 2 is data word 0.
   //

   wire [ 8: 0] mwWANT = (state == stateWRDATA) ? ({2'b0, word_cnt[7:1]} + 9'd4) : 9'd4;

   always @(posedge clk)
     begin
        if (rst | !mwACTIVE)
          begin
             mwHDR0     <= 0;
             mwHDR1     <= 0;
             mwDAT0     <= 0;
             mwDAT1     <= 0;
             mwFCNT     <= 0;
             mwSTART    <= 0;
             mwBUSY     <= 0;
             mwWAIT     <= 0;
             mwREQ      <= 0;
             mwINCBA <= 0;
             mwINCWC <= 0;
          end
        else
          begin
             mwREQ      <= 0;
             mwINCBA <= 0;
             mwINCWC <= 0;
             if (!mwSTART)
               begin
                  mwSTART <= 1;
                  mwFCNT  <= (rpSDOP == `sdopWR) ? 9'd2 : 9'd0;
               end
             else if (mwBUSY)
               begin
                  if (maintACKI)
                    begin
                       case (mwFCNT)
                         0: mwHDR0 <= devDATAI;
                         1: mwHDR1 <= devDATAI;
                         default:
                           if (mwFCNT[0])
                             mwDAT1 <= devDATAI;
                           else
                             mwDAT0 <= devDATAI;
                       endcase
                       mwINCBA <= 1;
                       mwINCWC <= 1;
                       mwFCNT     <= mwFCNT + 1'b1;
                       mwBUSY     <= 0;
                       mwWAIT     <= 1;
                    end
                  else
                    mwREQ     <= 1;
               end
             else if (mwWAIT)
               mwWAIT <= 0;
             else if (mwFCNT < mwWANT)
               begin
                  if (rpWCZ)
                    begin
                       if (mwFCNT[0])
                         mwDAT1 <= 0;
                       else
                         mwDAT0 <= 0;
                       mwFCNT <= mwFCNT + 1'b1;
                    end
                  else
                    begin
                       mwREQ     <= 1;
                       mwBUSY    <= 1;
                    end
               end
          end
     end

   //
   // ECC Generator
   //
   // The RP04/RP06 ECC is the remainder of the data field (as sent, LSB
   // first) times x^32, divided by x^32 + x^23 + x^21 + x^11 + x^2 + 1.
   // The register starts at zero and the remainder is sent MSB first in
   // the ECC field.
   //
   // Trace
   //  DSRPA TEST-350 (expects 024413142000 for the standard buffer, which
   //  is the last 8 data bits followed by the first 24 ECC bits)
   //

   localparam [31:0] eccPOLY = 32'h00a00805;    // x^23 + x^21 + x^11 + x^2 + 1

   reg [31:0] mwECC;

   always @(posedge clk)
     begin
        if (rst | (state != stateWRDATA) & (state != stateWRECC))
          mwECC <= 0;
        else if (simDMD & diag_clken & (state == stateWRDATA))
          mwECC <= {mwECC[30:0], 1'b0} ^ ((mwECC[31] ^ rpDWRD) ? eccPOLY : 32'b0);
     end

   //
   // Bit select.  bit_cnt is the bit being sent (LSB first).
   //

   wire [ 0:35] mwWORD = word_cnt[1] ? mwDAT1 : mwDAT0;
   wire [ 5: 0] mwLEFT = 6'd17 - bit_cnt;       // Bit in left half
   wire [ 5: 0] mwRGHT = 6'd35 - bit_cnt;       // Bit in right half

   always @*
     begin
        rpDWRD <= 0;
        case (state)
          stateWRHDR:
            case (word_cnt)
              19: rpDWRD <= (bit_cnt == 8) | (bit_cnt == 11) | (bit_cnt == 12);   // Pre-header sync byte
              20: rpDWRD <= (bit_cnt < 16) & mwHDR0[mwLEFT];                      // Header word 1
              21: rpDWRD <= (bit_cnt < 16) & mwHDR0[mwRGHT];                      // Header word 2
              22: rpDWRD <= (bit_cnt < 16) & mwHDR1[mwLEFT];                      // Key word 1
              23: rpDWRD <= (bit_cnt < 16) & mwHDR1[mwRGHT];                      // Key word 2
              30: rpDWRD <= (bit_cnt == 8) | (bit_cnt == 11) | (bit_cnt == 12);   // Post-header sync byte
              default: rpDWRD <= 0;
            endcase
          stateWRDATA:
            rpDWRD <= word_cnt[0] ? mwWORD[mwRGHT] : mwWORD[mwLEFT];
          stateWRECC:
            rpDWRD <= mwECC[5'd31 - {word_cnt[0], bit_cnt[3:0]}];
          default:
            rpDWRD <= 0;
        endcase
     end

`else

   always @*
     begin
        rpDWRD     <= 0;
     end

`endif

   //
   // ShiftRD Register
   //
   // Data is transferred LSB first
   //

   reg [17:0] shiftRD;

   always @(posedge clk)
     begin
        if (rst)
          shiftRD <= 0;
        else if (simDMD & diag_clken_p)
          shiftRD <= {rpDRDD, shiftRD[17:1]};
     end

   //
   // Sync byte detector
   //
   // Trace
   //  M7773/SN7/E26
   //  M7773/SN7/E30
   //  M7773/SN7/E33
   //  M7773/SN7/E55
   //

   assign rpSBD = (shiftRD[17:10] == 8'o031);

   //
   // Header CRC
   //

   wire crc_ok;
   wire crc_out;

   reg [1:0] opHCRC;

   always @*
     begin
        if (state == stateRDHDR)
          opHCRC <= `opHCRC_IN;
        else
          opHCRC <= `opHCRC_RST;
     end

   wire [15:0] hcrc;

   RPHCRC HCRC (
      .clk         (clk),
      .rst         (rst),
      .clken       (diag_clken_p),
      .opHCRC      (opHCRC),
      .in          (rpDRDD),
      .crc         (hcrc)
   );

   //
   // Header CRC Error - RPER1[HCRC]
   //
   // Asserted after peforming the CRC on the header (including the header CRC
   // itself) is not zero.
   //
   // Trace
   //  M7786/SS7/E68
   //  M7786/SS7/E78
   //  M7786/SS7/E82
   //  M7786/SS7/E90
   //

   assign rpSETHCRC = simDMD & diag_clken_p & (hcrc != 0) & (state == stateRDHDR) & (word_cnt == 4) & (bit_cnt == 15);

   //
   // Header words read in diagnostic mode
   //
   // The header bits arrive LSB first and shift into shiftRD from the top,
   // so after the 16th bit of a header word the word is in shiftRD[17:2].
   //
   //  Word 0: format (bit 12, 16-bit format) and cylinder (bits 9:0)
   //  Word 1: track (bits 13:8) and sector (bits 5:0)
   //

   reg [15:0] rdHDR0;
   reg [15:0] rdHDR1;

   always @(posedge clk)
     begin
        if (rst)
          begin
             rdHDR0 <= 0;
             rdHDR1 <= 0;
          end
        else if (simDMD & diag_clken & (state == stateRDHDR) & (bit_cnt == 15))
          begin
             if (word_cnt == 0)
               rdHDR0 <= shiftRD[17:2];
             if (word_cnt == 1)
               rdHDR1 <= shiftRD[17:2];
          end
     end

   //
   // Header Compare Error - RPER1[HCE]
   //
   // Asserted at the end of the header if the cylinder, track or sector in
   // the header is not the desired address.
   //
   // Format Error - RPER1[FER]
   //
   // Asserted at the end of the header if the format bit in the header does
   // not match the format selected in the offset register.
   //
   // Both are inhibited by RPOF[HCI] (see RPER1).
   //
   // Trace
   //  DSRPA TEST-340 (HCE), TEST-341 (FER), TEST-342 (HCI)
   //

   wire hdrEND = simDMD & diag_clken_p & (state == stateRDHDR) & (word_cnt == 4) & (bit_cnt == 15);

   assign rpSETHCE = hdrEND & ((rdHDR0[9:0]  != `rpDC_DCA(rpDC)) |
                               (rdHDR1[13:8] != `rpDA_TA(rpDA))  |
                               (rdHDR1[5:0]  != `rpDA_SA(rpDA)));

   assign rpSETFER = hdrEND & (rdHDR0[12] != rpFMT22);

   //
   // Drive Timing Error - RPER1[DTE]
   //
   // Asserted in Diagnostic Mode when an Sector Pulse is detected while the
   // drive is performing a data transfer.
   //
   // Trace
   //  M7773/SN0/E35
   //  M7773/SN0/E45
   //  M7773/SN0/E48
   //

   always @(posedge clk)
     begin
        if (rst)
          rpSETDTE <= 0;
        else
          rpSETDTE <= ((simDMD & rpDMD & rpDIND & (state == stateWRHDR    )) |
                       (simDMD & rpDMD & rpDIND & (state == stateWRDATA   )) |
                       (simDMD & rpDMD & rpDIND & (state == stateWRECC    )) |
                       (simDMD & rpDMD & rpDIND & (state == stateWRDATAGAP)) |
                       (simDMD & rpDMD & rpDIND & (state == stateRDPREHDR )) |
                       (simDMD & rpDMD & rpDIND & (state == stateRDHDR    )) |
                       (simDMD & rpDMD & rpDIND & (state == stateRDHDRGAP )) |
                       (simDMD & rpDMD & rpDIND & (state == stateRDDATA   )) |
                       (simDMD & rpDMD & rpDIND & (state == stateRDECC    )));
     end

   //
   // Index pulse counter for testing OPI
   //
   // This should set RPER1[OPI] on the third index pulse in maintenance mode.
   // This is required to pass DSRPA TEST-273.
   //
   // Trace
   //  M7786/SS0/E57
   //  M7786/SS0/E58
   //  M7786/SS0/E53
   //

   reg [1:0] index_cnt;

   always @(posedge clk)
     begin
        if (rst)
          index_cnt <= 0;
        else
          if (simDMD & rpDMD)
            begin
               if ((rpFUN != `funSEARCH) &
                   (rpFUN != `funWRCHK ) &
                   (rpFUN != `funWRCHKH) &
                   (rpFUN != `funWRITE ) &
                   (rpFUN != `funWRITEH) &
                   (rpFUN != `funREAD  ) &
                   (rpFUN != `funREADH ))
                 index_cnt <= 0;
               else if (diag_index)
                 index_cnt <= {index_cnt[0], 1'b1};
            end
          else
            index_cnt <= 0;
     end

   assign rpSETOPI = simDMD & rpDMD & rpDIND & index_cnt[1];

   //
   // State decode
   //

   assign rpSDREQ = (state == stateDATA);

   assign rpSETDCK = 0;         // FIXME
   assign rpZD     = 0;         // FIXME

`ifdef RPXX_SIMDMD

   //
   // Maintenance Mode Read Data
   //
   // In diagnostic mode a Read Header and Data (or Read Data) command takes
   // the sector one bit at a time from the diagnostic (RPMR[DRDD]) and
   // sends it to memory over the Massbus, like a real transfer:
   //
   //  - Read Header and Data stores two header words, then the data words.
   //  - Read Data stores only the data words.
   //
   // The header words have the same layout as the SD Card header (see
   // rp.sv): word 1 = header words 1 and 2 in bits 2-17 and 20-35, word 2 =
   // the two key words.  A data word is stored when both of its halves have
   // been received.  If the RH word count runs out, the rest is discarded.
   //
   // Trace
   //  DSRPA TEST-344, TEST-345
   //

   reg [15: 0] rdKEY0;                          // Key word 1
   reg [17: 0] mrLEFT;                          // Left half of data word
   reg [ 0:35] mrQ[0:3];                        // Words waiting for memory
   reg [ 2: 0] mrWP;                            // Queue write pointer
   reg [ 2: 0] mrRP;                            // Queue read pointer
   reg [ 0:35] mrDATA;                          // DMA data
   reg         mrBUSY;                          // DMA in progress
   reg         mrWAIT;                          // Wait for RHWC to update
   reg         mrREQ;                           // DMA request
   reg         mrINCBA;                         // Increment bus address
   reg         mrINCWC;                         // Increment word count

   wire mrACTIVE = simDMD & rpDMD &
                   ((rpSDOP == `sdopRDH) | (rpSDOP == `sdopRD)) &
                   ((state == stateSEARCH)   | (state == stateRDPREHDR) |
                    (state == stateRDHDR)    | (state == stateRDHDRGAP) |
                    (state == stateRDDATA)   | (state == stateRDECC)    |
                    (state == stateRDFIXECC));

   //
   // Last bit of a data half.  In 16-bit format the half is 16 bits and is
   // stored right justified in 18 bits.
   //

   wire        mrLAST = (rpFMT22 & (bit_cnt == 15)) | (bit_cnt == 17);
   wire [17:0] mrHALF = rpFMT22 ? {2'b0, shiftRD[17:2]} : shiftRD[17:0];

   always @(posedge clk)
     begin
        if (rst | !mrACTIVE)
          begin
             rdKEY0  <= 0;
             mrLEFT  <= 0;
             mrWP    <= 0;
             mrRP    <= 0;
             mrDATA  <= 0;
             mrBUSY  <= 0;
             mrWAIT  <= 0;
             mrREQ   <= 0;
             mrINCBA <= 0;
             mrINCWC <= 0;
          end
        else
          begin
             mrREQ   <= 0;
             mrINCBA <= 0;
             mrINCWC <= 0;

             //
             // Collect words from the bit stream
             //

             if (diag_clken & (state == stateRDHDR) & (bit_cnt == 15))
               begin
                  if (word_cnt == 2)
                    rdKEY0 <= shiftRD[17:2];
                  if ((word_cnt == 3) & (rpSDOP == `sdopRDH))
                    begin
                       mrQ[mrWP[1:0]]        <= {2'b0, rdHDR0, 2'b0, rdHDR1};
                       mrQ[mrWP[1:0] + 2'd1] <= {2'b0, rdKEY0, 2'b0, shiftRD[17:2]};
                       mrWP <= mrWP + 3'd2;
                    end
               end
             else if (diag_clken & (state == stateRDDATA) & mrLAST)
               begin
                  if (!word_cnt[0])
                    mrLEFT <= mrHALF;
                  else
                    begin
                       mrQ[mrWP[1:0]] <= {mrLEFT, mrHALF};
                       mrWP <= mrWP + 3'd1;
                    end
               end

             //
             // Send them to memory
             //

             if (mrBUSY)
               begin
                  if (maintACKI)
                    begin
                       mrINCBA <= 1;
                       mrINCWC <= 1;
                       mrBUSY  <= 0;
                       mrWAIT  <= 1;
                       mrRP    <= mrRP + 1'b1;
                    end
                  else
                    mrREQ <= 1;
               end
             else if (mrWAIT)
               mrWAIT <= 0;
             else if (mrWP != mrRP)
               begin
                  if (rpWCZ)
                    mrRP <= mrRP + 1'b1;
                  else
                    begin
                       mrDATA <= mrQ[mrRP[1:0]];
                       mrREQ  <= 1;
                       mrBUSY <= 1;
                    end
               end
          end
     end

   //
   // Maintenance DMA outputs
   //

   assign maintREQO  = mwREQ   | mrREQ;
   assign maintINCBA = mwINCBA | mrINCBA;
   assign maintINCWC = mwINCWC | mrINCWC;
   assign maintNPRO  = mrREQ;
   assign maintDATAO = mrDATA;

`else

   assign maintREQO  = 0;
   assign maintINCBA = 0;
   assign maintINCWC = 0;
   assign maintNPRO  = 0;
   assign maintDATAO = 0;

`endif

endmodule
