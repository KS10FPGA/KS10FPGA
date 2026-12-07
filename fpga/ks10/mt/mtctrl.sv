////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   MT State Machine
//
// File
//   mtctrl.v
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

`default_nettype none
`timescale 1ns/1ps

`include "mtcs1.vh"
`include "mttc.vh"

module MTCTRL (
      input  wire          clk,                 // Clock
      input  wire          rst,                 // Reset
      input  wire          mtINIT,              // Initialize
      input  wire          mtDRVCLR,            // Drive Clear
      input  wire          mtCLRATA,            // Clear ATA
      output logic         mtREQO,              // Request out
      input  wire          mtACKI,              // Acknowledge in
      input  wire  [ 0:35] mtDATAI,             // Data input (Writes)
      output logic [ 0:35] mtDATAO,             // Data output (Reads)
      output logic         mtNPRO,              // NPR direction
      output logic         mtINCWC,             // Increment word count
      output logic         mtINCBA,             // Increment bus address
      output logic         mtDECBA,             // Decrement bus address
      output logic         mtWCE,               // Write check error detected
      input  wire  [ 7: 0] mtMOL,               // Media on-line
      input  wire          mtWRL,               // Write lock
      input  wire          mtWRLO,              // Write lo word (addr 0x60 / bits[32:63])
      input  wire          mtWRHI,              // Write hi word (addr 0x64 / bits[ 0:31])
      input  wire  [ 3: 0] mtWSTRB,             // Write stobes (byte lanes)
      input  wire  [31: 0] mtCSLDATAI,          // Console data in
      output logic [63: 0] mtDIRO,              // Data interface register
      output logic [63: 0] mtDEBUG,             // Debug output
      input  wire          mtFCZ,               // Frame count is zero
      input  wire          mtFMTE,              // Format Error
      input  wire          mtNEF,               // Non-executable function
      input  wire          mtWCZ,               // Word count is zero
      input  wire  [ 2: 0] mtDEN,               // Density
      input  wire  [ 3: 0] mtFMT,               // Format
      input  wire          mtEVPAR,             // Even parity
      input  wire  [ 5: 1] mtFUN,               // Function
      input  wire          mtFUNGO,             // GO bit
      input  wire  [ 2: 0] mtSS,                // Slave Select
      output logic         mtGO,                // GO
      output wire          mtPIP,               // Positioning in progress (selected slave)
      output logic         mtACCL,              // Tape drive acceleration
      output logic         mtATA,               // Attention
      output logic         mtDRY,               // Tape drive is ready
      output logic         mtBOT,               // Beginning of tape
      output logic         mtEOT,               // End of tape
      output logic         mtTM,                // Tape mark
      output logic         mtSLA,               // Slave attention
      output logic         mtSSC,               // Slave status change
      output logic         mtIDB,               // ID Burst Found
      output logic         mtPES,               // Phase encoded status
      output logic [ 8: 0] mtMDF,               // Maintenance Data Field
      output logic         mtSDWN,              // Settle down
      output logic         mtINCFC,             // Increment frame counter
      output wire          mtSETFCE             // Frame count error
   );

   //
   // Parity Function
   //

   function [8:0] parity(logic [35:0] d, logic [3:0] fmt, logic evpar);
      case (fmt)
        `mtTC_FMT_CORDMP:
          begin
             parity[8] = d[35] ^ d[27] ^ d[19] ^ d[11];
             parity[7] = d[34] ^ d[26] ^ d[18] ^ d[10];
             parity[6] = d[33] ^ d[25] ^ d[17] ^ d[ 9];
             parity[5] = d[32] ^ d[24] ^ d[16] ^ d[ 8];
             parity[4] = d[31] ^ d[23] ^ d[15] ^ d[ 7] ^ d[ 3];
             parity[3] = d[30] ^ d[22] ^ d[14] ^ d[ 6] ^ d[ 2];
             parity[2] = d[29] ^ d[21] ^ d[13] ^ d[ 5] ^ d[ 1];
             parity[1] = d[28] ^ d[20] ^ d[12] ^ d[ 4] ^ d[ 0];
             //
             // Five frames per word, each with its own parity bit.  With odd
             // parity, each frame inverts its parity bit so the word inverts
             // the LRC parity bit once.  See DSTUA GETLRC.  (COMPAT has four
             // frames, so the inversions cancel.)
             //
             parity[0] = (parity[8] ^ parity[7] ^ parity[6] ^ parity[5] ^
                          parity[4] ^ parity[3] ^ parity[2] ^ parity[1] ^ !evpar); // vertical parity
          end
        `mtTC_FMT_COMPAT:
          begin
             parity[8] = d[35] ^ d[27] ^ d[19] ^ d[11];
             parity[7] = d[34] ^ d[26] ^ d[18] ^ d[10];
             parity[6] = d[33] ^ d[25] ^ d[17] ^ d[ 9];
             parity[5] = d[32] ^ d[24] ^ d[16] ^ d[ 8];
             parity[4] = d[31] ^ d[23] ^ d[15] ^ d[ 7];
             parity[3] = d[30] ^ d[22] ^ d[14] ^ d[ 6];
             parity[2] = d[29] ^ d[21] ^ d[13] ^ d[ 5];
             parity[1] = d[28] ^ d[20] ^ d[12] ^ d[ 4];
             parity[0] = parity[8] ^ parity[7] ^ parity[6] ^ parity[5] ^
                         parity[4] ^ parity[3] ^ parity[2] ^ parity[1]; // vertical parity
          end
        default:
          parity = 0;
      endcase
   endfunction

   //
   // State Definition
   //

   logic      [7:0] state;
   localparam [7:0] stateINIT      =  0,        // Initialize
                    stateIDLE      =  1,        // Wait for something to do
                    stateDLY       =  2,        // Delay a clock cycle
                    stateTSTERR    =  3,        // Test for errors
                    stateSDWN      =  4,        // Settle down time
                    stateDECODE    =  5,        // Decode the command
                    stateACCL      =  6,        // Wait for transport to accelerate to speed
                    stateSTARTEXEC =  7,        // Prepare to execute a command
                    stateEXECCMD   =  8,        // Let the software execute the commad
                    stateWRCHK     =  9,        // Write check fwd/rev
                    stateWRCHK0    = 10,        // Write check fwd/rev
                    stateWRCHK1    = 11,        // Write check fwd/rev
                    stateREAD      = 12,        // Read  forward
                    stateREAD0     = 13,        // Read  fwd/rev accessing data
                    stateREAD1     = 14,        // Read  fwd/rev accessing data
                    stateWRITE     = 15,        // Write forward
                    stateWRITE0    = 16,        // Write forward
                    stateWRITE1    = 17,        // Write forward
                    stateWRITE2    = 18,        // Write forward
                    stateDONE      = 31;        // Done

   //
   // Command latch
   //
   //  The function, slave, density and format are captured when a command
   //  starts.  The program can write MTTC (to look at another slave) and
   //  MTCS1 while a command is still in progress: TOPS-20 polls every slave
   //  when it services an attention.  The command in progress, and the
   //  console that carries it out, must keep using the values it started
   //  with.  Before this, a rewind could reach the console as a No-Op on
   //  another slave and never complete.
   //

   logic [ 5: 1] cmdFUN;
   logic [ 2: 0] cmdSS;
   logic [ 2: 0] cmdDEN;
   logic [ 3: 0] cmdFMT;

   wire          opIDLE = (state == stateIDLE) | (state == stateINIT);
   wire [ 5: 1]  opFUN  = opIDLE ? mtFUN : cmdFUN;
   wire [ 2: 0]  opSS   = opIDLE ? mtSS  : cmdSS;
   wire [ 2: 0]  opDEN  = opIDLE ? mtDEN : cmdDEN;
   wire [ 3: 0]  opFMT  = opIDLE ? mtFMT : cmdFMT;

   //
   // Rewind, unload and read-in preset
   //
   //  On a real TM03 a rewind belongs to the slave: the formatter reports
   //  DRY and ATA as soon as the rewind starts and is then free to run
   //  commands on other slaves.  The slave shows PIP until it reaches BOT,
   //  when the formatter raises ATA and SSC again.
   //
   //  Here the console performs the rewind.  The state machine hands the
   //  command to the console, which acknowledges it (READY) at once and
   //  rewinds in that slave's own thread.  The formatter then returns to
   //  idle.  When the slave reaches BOT the console writes mtDIR[REWDONE]
   //  with the slave number in mtDIR[SS]; that clears the slave's PIP,
   //  sets its BOT, clears its EOT and raises ATA and SSC.
   //
   //  The hand-off is short, but while it is in progress (rewBUSY):
   //
   //  - A command issued for another slave is held (mtPEND) and started
   //    as soon as the formatter is idle.
   //
   //  - A drive clear or controller clear clears the attention and status
   //    change bits but does not abort the hand-off, so the rewind is
   //    never lost.  TOPS-20 drive-clears the drives it polls after every
   //    attention.
   //

   wire rewBUSY = !opIDLE & ((cmdFUN == `mtCS1_FUN_REWIND) |
                             (cmdFUN == `mtCS1_FUN_UNLOAD) |
                             (cmdFUN == `mtCS1_FUN_PRESET));

   logic         mtPEND;
   logic [ 5: 1] pendFUN;
   logic [ 2: 0] pendSS;
   logic [ 2: 0] pendDEN;
   logic [ 3: 0] pendFMT;

   always @(posedge clk)
     begin
        if (rst | (mtINIT & !rewBUSY))
          begin
             cmdFUN  <= 0;
             cmdSS   <= 0;
             cmdDEN  <= 0;
             cmdFMT  <= 0;
             mtPEND  <= 0;
             pendFUN <= 0;
             pendSS  <= 0;
             pendDEN <= 0;
             pendFMT <= 0;
          end
        else if ((state == stateIDLE) & (mtFUNGO | mtPEND))
          begin
             cmdFUN <= mtPEND ? pendFUN : mtFUN;
             cmdSS  <= mtPEND ? pendSS  : mtSS;
             cmdDEN <= mtPEND ? pendDEN : mtDEN;
             cmdFMT <= mtPEND ? pendFMT : mtFMT;
             mtPEND <= 0;
          end
        else if (mtINIT)
          mtPEND <= 0;
        else if (mtFUNGO & rewBUSY &
                 (mtFUN != `mtCS1_FUN_NOP) & (mtFUN != `mtCS1_FUN_DRVCLR))
          begin
             mtPEND  <= 1;
             pendFUN <= mtFUN;
             pendSS  <= mtSS;
             pendDEN <= mtDEN;
             pendFMT <= mtFMT;
          end
     end

   //
   // mtDIR[REWDONE] - the console reports that slave mtDIR[SS] reached BOT
   //
   //  Only the high word is written.  Bit 61 was mtDIR[INIT], which is no
   //  longer used.
   //

   localparam int bREWDONE = 61-32;

   wire       rewDONE = mtWRHI & mtWSTRB[3] & mtCSLDATAI[bREWDONE];
   wire [2:0] rewSS   = mtCSLDATAI[58-32:56-32];

   //
   // Positioning in progress, per slave
   //
   //  Set while the rewind is handed to the console, cleared when the
   //  console reports BOT.  A slave going on-line or off-line also clears
   //  it so that it can never be left set.  Space forward and space
   //  reverse keep the formatter busy and use mtPIPR, which is only
   //  reported for the slave being spaced.  MTDS[PIP] shows the selected
   //  slave.
   //

   logic       mtPIPR;
   logic [7:0] mtPIPA;
   logic [7:0] lastMOL;                 // Last MOL

   always @(posedge clk)
     begin
        if (rst)
          mtPIPA <= 0;
        else
          for (int i = 0; i < 8; i++)
            if ((state == stateACCL) & rewBUSY & (cmdSS == i))
              mtPIPA[i] <= 1;
            else if ((rewDONE & (rewSS == i)) | (mtMOL[i] != lastMOL[i]))
              mtPIPA[i] <= 0;
     end

   assign mtPIP = mtPIPA[mtSS] | (mtPIPR & !opIDLE & (mtSS == cmdSS));
   //
   // Timing parameters
   //

   localparam [31:0] mtACCLVAL = (0.0032000 * `CLKFRQ);   // Offset delay (3.2 ms)
   localparam [31:0] mtACCLWRB = (0.0525000 * `CLKFRQ);   // Write at BOT (52.5 ms)
   localparam [31:0] mtACCLRDB = (0.0065000 * `CLKFRQ);   // Read at BOT (6.5 ms)
   localparam [31:0] mtACCLRD  = (0.0006250 * `CLKFRQ);   // Read not at BOT (625 us)
   localparam [31:0] mtSDWNVAL = (0.0100000 * `CLKFRQ);   // Settle-down timer (10.0 ms)

   //
   // Bit positions in mtDIR
   //

   localparam int bREAD   = 63-32,
                  bSTB    = 62-32,
                  bINIT   = 61-32,
                  bREADY  = 60-32,
                  bINCFC  = 59-32,
                  bWCZ    = 43-32,
                  bFCZ    = 42-32,
                  bSETBOT = 41-32,
                  bCLRBOT = 40-32,
                  bSETEOT = 39-32,
                  bCLREOT = 38-32,
                  bSETTM  = 37-32,
                  bCLRTM  = 36-32;

   //
   // mtDIR[READY]
   //
   // The state machine negates this bit to indicate to the software to execute
   // a command.
   //
   // When the command is completed, the software should assert the READY bit.
   //

   logic mtREADY;

   always @(posedge clk)
     begin
        if (rst | (state == stateINIT) | (mtWSTRB[3] & mtWRHI & mtCSLDATAI[bREADY]))
          mtREADY <= 1;
        else if ((state == stateWRITE    ) |
                 (state == stateREAD     ) |
                 (state == stateWRCHK    ) |
                 (state == stateSTARTEXEC))
          mtREADY <= 0;
     end

   //
   // mtDIR[INCFC] - Increment Frame Count
   //
   //  The console software sets this bit to increment the Frame Counter
   //  The FPGA resets this bit after reading.
   //

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          mtINCFC <= 0;
        else
          mtINCFC <= mtWRHI & mtWSTRB[3] & mtCSLDATAI[bINCFC];
     end

   //
   // Frame Count Error (MTER[FCE])
   //
   //  A space operation increments the Frame Counter once for each record
   //  (or tape mark) that it spaces over.  When the space operation stops
   //  before the Frame Counter reaches zero (it stopped at a tape mark, BOT
   //  or EOT) the formatter sets FCE.
   //
   //  See DSTUA TST114-TST122 subtests 8 and 9.
   //
   //  A read or write check that reads a tape mark also sets FCE.  FCE sets
   //  ERR, which raises ATA and, because the transfer is still in progress,
   //  Massbus EXC (RHCS1[TRE]).  This follows SIMH pdp11_tu.c ("tape mark on
   //  a data transfer sets FCE and Massbus EXC").  The console software sets
   //  or clears TM for each record a read passes, so TM is current here.
   //

   wire mtRDFUN = ((opFUN == `mtCS1_FUN_RDFWD   ) |
                   (opFUN == `mtCS1_FUN_RDREV   ) |
                   (opFUN == `mtCS1_FUN_WRCHKFWD) |
                   (opFUN == `mtCS1_FUN_WRCHKREV));

   assign mtSETFCE = ((state == stateEXECCMD) & mtREADY &
                      ((!mtFCZ & ((opFUN == `mtCS1_FUN_SPCFWD) | (opFUN == `mtCS1_FUN_SPCREV))) |
                       (mtTM & mtRDFUN)));

   //
   // mtDIR[BOT] - Beginning of tape
   //
   //  The console software sets these bits to indicate a beginning of tape
   //  condition.  The FPGA does not modify this bit.
   //
   //  Each tape transport maintains its own BOT signal
   //

   logic mtBOTA[7:0];

   always @(posedge clk)
     begin
        if (rst)
          begin
             mtBOTA[0] <= 0;
             mtBOTA[1] <= 0;
             mtBOTA[2] <= 0;
             mtBOTA[3] <= 0;
             mtBOTA[4] <= 0;
             mtBOTA[5] <= 0;
             mtBOTA[6] <= 0;
             mtBOTA[7] <= 0;
          end
        else if (mtWRHI & mtWSTRB[1] & mtCSLDATAI[bCLRBOT])
          mtBOTA[opSS] <= 0;
        else if (mtWRHI & mtWSTRB[1] & mtCSLDATAI[bSETBOT])
          mtBOTA[opSS] <= 1;
        else if (rewDONE)
          mtBOTA[rewSS] <= 1;
     end

   assign mtBOT  = mtBOTA[mtSS];                // Selected slave (MTDS)
   wire   opBOT  = mtBOTA[opSS];                // Slave of the command

   //
   // mtDIR[EOT] - End of tape
   //
   //  The console software sets these bits to indicate a end of tape
   //  condition.  The FPGA does not modify this bit.
   //
   //  Each tape transport maintains its own EOT signal
   //

   logic mtEOTA[7:0];

   always @(posedge clk)
     begin
        if (rst)
          begin
             mtEOTA[0] <= 0;
             mtEOTA[1] <= 0;
             mtEOTA[2] <= 0;
             mtEOTA[3] <= 0;
             mtEOTA[4] <= 0;
             mtEOTA[5] <= 0;
             mtEOTA[6] <= 0;
             mtEOTA[7] <= 0;
          end
        else if (mtWRHI & mtWSTRB[0] & mtCSLDATAI[bCLREOT])
          mtEOTA[opSS] <= 0;
        else if (mtWRHI & mtWSTRB[0] & mtCSLDATAI[bSETEOT])
          mtEOTA[opSS] <= 1;
        else if (rewDONE)
          mtEOTA[rewSS] <= 0;
     end

   assign mtEOT = mtEOTA[mtSS];                 // Selected slave (MTDS)
   wire   opEOT = mtEOTA[opSS];                 // Slave of the command

   //
   // mtIDB - ID Burst
   //
   //  The IDB logic uses the PES logic.
   //
   //  Each tape transport maintains its own IDB signal
   //

   logic mtIDBA[7:0];

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          begin
             mtIDBA[0] <= 0;
             mtIDBA[1] <= 0;
             mtIDBA[2] <= 0;
             mtIDBA[3] <= 0;
             mtIDBA[4] <= 0;
             mtIDBA[5] <= 0;
             mtIDBA[6] <= 0;
             mtIDBA[7] <= 0;
          end
        else if (((state == stateDECODE) & (opFUN == `mtCS1_FUN_WRFWD ) & opBOT) |
                 ((state == stateDECODE) & (opFUN == `mtCS1_FUN_RDFWD ) & opBOT) |
                 ((state == stateDECODE) & (opFUN == `mtCS1_FUN_SPCFWD) & opBOT))
          mtIDBA[opSS] <= mtPES;
     end

   assign mtIDB = mtIDBA[mtSS];

   //
   // mtPES
   //
   //  This signal emulates the formatting state off the tape.  Unlike a real
   //  tape, this state is not persistent (not written on the tape). This signal
   //  maintains semi-persitent state that is not reset by Drive Clear, etc.
   //  This should be good enough for the diagnostics.
   //
   //  mtPES is negated when the tape transport is taken off-line (or unloaded),
   //  or the tape transport is written in NRZI mode at BOT. mtPES not not
   //  negated by a Massbus INIT signal.
   //
   //  mtPES is asserted when the tape transport is written in PE mode at BOT.
   //
   //  A write forward, a write tape mark or an erase all write on the tape.
   //
   //  Each tape transport maintains its own mtPES signal
   //

   logic mtPESA[7:0];

   always @(posedge clk)
     begin
        if (rst)
          begin
             mtPESA[0] <= 0;
             mtPESA[1] <= 0;
             mtPESA[2] <= 0;
             mtPESA[3] <= 0;
             mtPESA[4] <= 0;
             mtPESA[5] <= 0;
             mtPESA[6] <= 0;
             mtPESA[7] <= 0;
          end
        else if ((state == stateIDLE) & mtBOT & ((mtFUN == `mtCS1_FUN_WRFWD) |
                                                 (mtFUN == `mtCS1_FUN_WRTM ) |
                                                 (mtFUN == `mtCS1_FUN_ERASE)))
          mtPESA[mtSS] <= (mtDEN == `mtTC_DEN_1600);
        else if (mtSLA)
          mtPESA[mtSS] <= 0;
     end

   assign mtPES = mtPESA[mtSS];

   //
   // mtDIR[TM] - Tape Mark
   //
   //  The console software sets this bit to indicate a tape mark condition.
   //  The FPGA does not modify this bit.
   //

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | mtWRHI & mtWSTRB[0] & mtCSLDATAI[bCLRTM])
          mtTM <= 0;
        else if (mtWRHI & mtWSTRB[0] & mtCSLDATAI[bSETTM])
          mtTM <= 1;
     end

   //
   // mtDATAO
   //
   // There is an endian-swap here.
   //

   always @(posedge clk)
     begin
        if (rst)
          mtDATAO <= 0;
        else
          begin
             if (mtWRHI & mtWSTRB[0] & !rewDONE)
               mtDATAO[ 0: 3] <= mtCSLDATAI[3 : 0];
             if (mtWRLO & mtWSTRB[3])
               mtDATAO[ 4:11] <= mtCSLDATAI[31:24];
             if (mtWRLO & mtWSTRB[2])
               mtDATAO[12:19] <= mtCSLDATAI[23:16];
             if (mtWRLO & mtWSTRB[1])
               mtDATAO[20:27] <= mtCSLDATAI[15: 8];
             if (mtWRLO & mtWSTRB[0])
               mtDATAO[28:35] <= mtCSLDATAI[ 7: 0];
          end
     end

   //
   // State Machine
   //

   logic         mtFWD;                 // Direction of last motion
   logic         mtSTB;                 // Strobe out
   logic [35: 0] mtDIRD;                // Data from tape controller to console processor
   logic [15: 0] mtRDCNT;               // Read counter
   logic [15: 0] mtWRCNT;               // Write counter
   logic [31: 0] mtACCLTIM;             // Delay timer
   logic [31: 0] mtSDWNTIM;             // Settle-down timer

   always @(posedge clk)
     begin
        if (rst | ((mtINIT | mtDRVCLR) & !rewBUSY))
          begin
             mtGO      <= 0;
             mtACCL    <= 1;
             mtACCLTIM <= 0;
             mtSLA     <= 0;
             mtPIPR    <= 0;
             mtATA     <= 0;
             mtSSC     <= 0;
             mtDRY     <= 1;
             mtWCE     <= 0;
             mtSTB     <= 0;
             mtMDF     <= 0;
             mtDIRD    <= 0;
             mtREQO    <= 0;
             mtNPRO    <= 0;
             mtINCWC   <= 0;
             mtINCBA   <= 0;
             mtDECBA   <= 0;
             state     <= stateINIT;
             if (rst)
               begin
                  mtFWD      <= 0;
                  mtSDWN     <= 0;
                  mtSDWNTIM  <= 0;
                  lastMOL[0] <= 0;
                  lastMOL[1] <= 0;
                  lastMOL[2] <= 0;
                  lastMOL[3] <= 0;
                  lastMOL[4] <= 0;
                  lastMOL[5] <= 0;
                  lastMOL[6] <= 0;
                  lastMOL[7] <= 0;
                  mtRDCNT    <= 0;
                  mtWRCNT    <= 0;
               end
             else if (mtDRVCLR)
               begin
                  ;
               end
          end
        else if (mtINIT | mtDRVCLR)
          begin
             mtATA <= 0;
             mtSSC <= 0;
             mtSLA <= 0;
          end
        else
          begin

             //
             // Handle transitions of MOL for each transport
             //
             //  A transport going on-line or off-line sets SSC and ATA so
             //  that the program gets an attention interrupt.  TOPS-20
             //  only re-examines its tape drives (and finishes MOUNTR's
             //  rewinds) when an attention arrives.  SLA is set only when
             //  the transport that changed is the selected one.  SIMH's
             //  pdp10_tu.c does the same in tu_attach() and tu_detach().
             //

             if (mtMOL != lastMOL)
               begin
                  mtSSC <= 1;
                  mtATA <= 1;
                  if (mtMOL[mtSS] != lastMOL[mtSS])
                    mtSLA <= 1;
               end
             lastMOL[0] <= mtMOL[0];
             lastMOL[1] <= mtMOL[1];
             lastMOL[2] <= mtMOL[2];
             lastMOL[3] <= mtMOL[3];
             lastMOL[4] <= mtMOL[4];
             lastMOL[5] <= mtMOL[5];
             lastMOL[6] <= mtMOL[6];
             lastMOL[7] <= mtMOL[7];

             //
             // Update Settledown Timer
             //

             if (mtSDWNTIM != 0)
               mtSDWNTIM <= mtSDWNTIM - 1'b1;
             else
               mtSDWN <= 0;

             //
             // Clear ATA
             //

             if (mtCLRATA)
               mtATA <= 0;

             //
             // A slave reached BOT after a rewind, unload or preset
             //

             if (rewDONE)
               begin
                  mtATA <= 1;
                  mtSSC <= 1;
               end

             //
             // Handle state machine
             //

             case (state)

               //
               // stateINIT
               //

               stateINIT:
                 state <= stateIDLE;

               //
               // stateIDLE
               //
               // Wait for a command to go process
               //

               stateIDLE:
                 if (mtFUNGO | mtPEND)
                   state <= stateDLY;

               //
               // stateDLY
               //
               // Delay a clock cycle. Wait for errors to propigate, if any.
               //

               stateDLY:
                 state <= stateTSTERR;

               //
               // stateTSTERR
               //
               // Test for Errors. Abort commands if any errors.
               //
               // The purpose of this logic is to quickly triage the command and
               // decide what to do.
               //

               stateTSTERR:
                 if (!mtNEF & !mtFMTE)
                   begin
                      case (opFUN)

                        //
                        // Commands that don't require motion
                        //

                        `mtCS1_FUN_NOP,
                        `mtCS1_FUN_DRVCLR:
                          begin
                             state <= stateIDLE;
                          end

                        //
                        // Rewind commands
                        //

                        `mtCS1_FUN_UNLOAD,
                        `mtCS1_FUN_REWIND,
                        `mtCS1_FUN_PRESET:
                          begin
                             mtGO <= 1;
                             if (mtSDWN & mtFWD)
                               begin
                                  mtDRY <= 0;
                                  state <= stateSDWN;
                               end
                             else
                               state <= stateDECODE;
                          end

                        //
                        // Reverse commands
                        //

                        `mtCS1_FUN_SPCREV,
                        `mtCS1_FUN_WRCHKREV,
                        `mtCS1_FUN_RDREV:
                          begin
                             mtGO <= 1;
                             if (opBOT)
                               state <= stateDONE;
                             else if (mtSDWN & mtFWD)
                               state <= stateSDWN;
                             else
                               state <= stateDECODE;
                          end

                        //
                        // Forward commands that can be write protected
                        //

                        `mtCS1_FUN_ERASE,
                        `mtCS1_FUN_WRTM,
                        `mtCS1_FUN_WRFWD:
                          begin
                             mtGO  <= 1;
                             mtDRY <= 0;
                             if (mtWRL)
                               state <= stateDONE;
                             else if (mtSDWN & !mtFWD)
                               state <= stateSDWN;
                             else
                               state <= stateDECODE;
                          end

                        //
                        // Forward commands
                        //

                        `mtCS1_FUN_SPCFWD,
                        `mtCS1_FUN_WRCHKFWD,
                        `mtCS1_FUN_RDFWD:
                          begin
                             mtGO <= 1;
                             if (mtSDWN & !mtFWD)
                               state <= stateSDWN;
                             else
                               state <= stateDECODE;
                          end
                      endcase
                   end

               //
               // stateSDWN:
               //   Settling down time
               //

               stateSDWN:
                 begin
                    mtDRY <= 0;
                    if (!mtSDWN)
                      state <= stateDECODE;
                 end

               //
               // stateDECODE:
               //

               stateDECODE:
                 begin

                    //
                    // Stop settle down timer
                    //

                    mtSDWNTIM <= 0;
                    mtSDWN <= 0;

                    //
                    // Decode Command (Function)
                    //
                    // Trace:
                    //  M8909/MBI5/E67
                    //  See truth table for PROM.
                    //

                    case (opFUN)

                      //
                      // Rewind-like commands
                      //
                      //  If this is a direction change, wait for SDWN
                      //  if necessary.
                      //
                      //  Rewind-like commands signal MTDS[DRY] and ATA
                      //  immediately, with PIP set until the rewind
                      //  completes; completion raises ATA and SSC again.
                      //  At BOT the command completes at once with SSC.
                      //  DSTUA TST105, TST153 and TST154 check this.
                      //  See "Rewind in progress" above for how commands
                      //  and drive clears are handled meanwhile.
                      //
                      //  See TM03 Magnetic Tape Formatter User Guide
                      //  Section 2.3.3 for details on this function.
                      //

                      `mtCS1_FUN_UNLOAD,
                      `mtCS1_FUN_REWIND,
                      `mtCS1_FUN_PRESET:
                        begin

                           //
                           // Drive is at BOT
                           //

                           if (opBOT)
                             begin
                                mtDRY <= 1;
                                mtATA <= 1;
                                mtSSC <= 1;
                                state <= stateDONE;
                             end

                           //
                           // Drive is not at BOT
                           //

                           else
                             begin
                                mtDRY     <= 1;
                                mtATA     <= 1;
                                mtACCLTIM <= mtACCLVAL;
                                state     <= stateACCL;
                             end
                        end

                      //
                      // Space forward and space reverse set PIP
                      //

                      `mtCS1_FUN_SPCFWD,
                      `mtCS1_FUN_SPCREV:
                        begin
                           mtDRY     <= 0;
                           mtPIPR    <= 1;
                           mtACCLTIM <= mtACCLVAL;
                           state     <= stateACCL;
                        end

                      //
                      // Everything else
                      //
                      //  The TU77 takes much longer to start from BOT.
                      //

                      default:
                        begin
                           mtDRY     <= 0;
                           state     <= stateACCL;
                           case (opFUN)
                             `mtCS1_FUN_WRFWD:
                               mtACCLTIM <= opBOT ? mtACCLWRB : mtACCLVAL;
                             `mtCS1_FUN_RDFWD,
                             `mtCS1_FUN_WRCHKFWD:
                               mtACCLTIM <= opBOT ? mtACCLRDB : mtACCLRD;
                             `mtCS1_FUN_RDREV,
                             `mtCS1_FUN_WRCHKREV:
                               mtACCLTIM <= mtACCLRD;
                             default:
                               mtACCLTIM <= mtACCLVAL;
                           endcase
                        end

                    endcase
                 end

               //
               // stateACCL
               //  Wait for ACCL timer to expire.
               //

               stateACCL:
                 if (mtACCLTIM == 0)
                   begin
                      mtACCL <= 0;
                      case (opFUN)
                        `mtCS1_FUN_WRCHKFWD,
                        `mtCS1_FUN_WRCHKREV:
                          begin
                             state <= stateWRCHK;
                          end
                        `mtCS1_FUN_WRFWD:
                          begin
                             state <= stateWRITE;
                          end
                        `mtCS1_FUN_RDFWD,
                        `mtCS1_FUN_RDREV:
                          begin
                             state <= stateREAD;
                          end
                        default:
                          begin
                             state <= stateSTARTEXEC;
                          end
                      endcase
                   end
                 else
                   mtACCLTIM <= mtACCLTIM - 1'b1;

               //
               // stateWRCHK
               //  Write check forward or write check reverse
               //

               stateWRCHK:
                 begin
                    mtNPRO  <= 1;
                    mtMDF   <= 0;
                    mtFWD   <= (opFUN == `mtCS1_FUN_WRCHKFWD);
                    mtRDCNT <= mtRDCNT + 1'b1;
                    state   <= stateWRCHK0;
                 end

               //
               // stateWRCHK0
               //  Read data from console processor. Start an NPRO cycle.
               //
               //  This is a loop destination
               //

               stateWRCHK0:
                 begin
                    mtDECBA <= 0;
                    mtINCBA <= 0;
                    mtINCWC <= 0;
                    if (mtREADY)
                      begin
                         state <= stateDONE;
                      end
                    else if (mtWRHI & mtWSTRB[3] & mtCSLDATAI[bSTB])
                      begin
                         mtREQO <= 1;
                         state  <= stateWRCHK1;
                      end
                 end

               //
               // stateWRCHK1
               //
               //  Wait for NPR ACK.
               //  Modify the Base Address Register and increment the Word Count Register
               //  Loop
               //

               stateWRCHK1:
                 if (mtACKI)
                   begin
                      mtREQO  <= 0;
                      mtDECBA <= (opFUN == `mtCS1_FUN_WRCHKREV);
                      mtINCBA <= (opFUN == `mtCS1_FUN_WRCHKFWD);
                      mtINCWC <= 1;
                      state   <= stateWRCHK0;
                   end

               //
               // stateWRITE
               //  Write forward
               //

               stateWRITE:
                 begin
                    mtNPRO  <= 0;
                    mtMDF   <= 0;
                    mtFWD   <= 1;
                    mtWRCNT <= mtWRCNT + 1'b1;
                    state   <= stateWRITE0;
                 end

               //
               // stateWRITE0
               //  Start NPR cycle to read data from memory.
               //
               //  This is a loop destination
               //

               stateWRITE0:
                 begin
                    mtDECBA <= 0;
                    mtINCBA <= 0;
                    mtINCWC <= 0;
                    if (mtREADY)
                      begin
                         state <= stateDONE;
                      end
                    else
                      begin
                         mtREQO <= 1;
                         state <= stateWRITE1;
                      end
                 end

               //
               // stateWRITE1
               //
               //  Wait for NPR ACK.  Assert mtSTB
               //

               stateWRITE1:
                 begin
                    if (mtACKI)
                      begin
                         mtREQO <= 0;
                         mtSTB  <= 1;
                         mtDIRD <= mtDATAI;     // endian swap here
                         // The NPR after the last word only tells the software
                         // that the transfer is done.  It is not written to tape.
                         if (!mtWCZ & !mtFCZ)
                           mtMDF <= mtMDF ^ parity(mtDATAI, opFMT, mtEVPAR);
                         state  <= stateWRITE2;
                      end
                 end

               //
               // stateWRITE2
               //
               //  Wait for software to negate mtSTB
               //

               stateWRITE2:
                 begin
                    if (mtWRHI & mtWSTRB[3] & !mtCSLDATAI[bSTB] & !rewDONE)
                      begin
                         mtSTB   <= 0;
                         mtDIRD  <= 0;
                         mtDECBA <= 0;
                         mtINCBA <= 1;
                         mtINCWC <= 1;
                         state   <= stateWRITE0;
                      end
                 end

               //
               // stateREAD
               //  Read Forward or Read Reverse
               //

               stateREAD:
                 begin
                    mtNPRO  <= 1;
                    mtMDF   <= 0;
                    mtFWD   <= (opFUN == `mtCS1_FUN_RDFWD);
                    mtRDCNT <= mtRDCNT + 1'b1;
                    state   <= stateREAD0;
                 end

               //
               // stateREAD0
               //  Read data from console processor. Start an NPRO cycle.
               //
               //  This is a loop destination
               //

               stateREAD0:
                 begin
                    mtDECBA <= 0;
                    mtINCBA <= 0;
                    mtINCWC <= 0;
                    if (mtREADY)
                      begin
                         state <= stateDONE;
                      end
                    else if (mtWRHI & mtWSTRB[3] & mtCSLDATAI[bSTB])
                      begin
                         mtREQO <= 1;
                         state  <= stateREAD1;
                      end
                 end

               //
               // stateREAD1
               //
               //  Wait for NPR ACK.
               //  Modify the Base Address Register and increment the Word
               //  Count Register.
               //  Loop
               //

               stateREAD1:
                 if (mtACKI)
                   begin
                      mtREQO  <= 0;
                      mtDECBA <= (opFUN == `mtCS1_FUN_RDREV);
                      mtINCBA <= (opFUN == `mtCS1_FUN_RDFWD);
                      mtINCWC <= 1;
                      state   <= stateREAD0;
                   end

               //
               // stateSTARTEXEC:
               //

               stateSTARTEXEC:
                 begin
                    state <= stateEXECCMD;
                 end

               //
               // statEXECCMD
               //  Wait for the software to do it's thing.
               //  These are commands that don't exchange data.
               //  The software sets READY when it is completed.
               //
               //  A command that doesn't transfer data reports its
               //  completion with ATA.  The RH11 only signals RDY for
               //  data transfers, so without ATA the program never sees
               //  the end of a space, write tape mark or erase.  TOPS-20
               //  waits for the attention interrupt and reports OVRDTA
               //  (overdue transfer) when it doesn't arrive.
               //

               stateEXECCMD:
                 if (mtREADY)
                   begin
                      case (opFUN)
                        `mtCS1_FUN_UNLOAD,
                        `mtCS1_FUN_REWIND,
                        `mtCS1_FUN_PRESET:
                          begin
                             mtFWD <= 0;        // ATA and SSC come with REWDONE
                          end
                        `mtCS1_FUN_WRTM,
                        `mtCS1_FUN_ERASE,
                        `mtCS1_FUN_SPCFWD:
                          begin
                             mtFWD <= 1;
                             mtATA <= 1;
                          end
                        `mtCS1_FUN_SPCREV:
                          begin
                             mtFWD <= 0;
                             mtATA <= 1;
                          end
                      endcase
                      state <= stateDONE;
                   end

               //
               // stateDONE:
               //  Report drive ready
               //
               //  ATA is asserted at the end of a data transfer when EOT is up.
               //  See DSTUA TST167.
               //

               stateDONE:
                 begin
                    if (opEOT & ((opFUN == `mtCS1_FUN_WRFWD   ) |
                                 (opFUN == `mtCS1_FUN_RDFWD   ) |
                                 (opFUN == `mtCS1_FUN_RDREV   ) |
                                 (opFUN == `mtCS1_FUN_WRCHKFWD) |
                                 (opFUN == `mtCS1_FUN_WRCHKREV)))
                      mtATA <= 1;
                    mtGO      <= 0;
                    mtPIPR    <= 0;
                    mtDRY     <= 1;
                    mtREQO    <= 0;
                    mtNPRO    <= 0;
                    mtSDWN    <= 1;
                    mtACCL    <= 1;
                    mtSDWNTIM <= mtSDWNVAL;
                    state     <= stateIDLE;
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
   // Data Interface Register
   //

   assign mtDIRO = {// Byte 3
                    mtNPRO,     // 63 (READ/Deprecated)
                    mtSTB,      // 62 STB
                    1'b0,       // 61 REWDONE (write only)
                    mtREADY,    // 60 READY
                    mtINCFC,    // 59 INCFC
                    opSS[2:0],  // 58-56
                    // Byte 2
                    opDEN[2:0], // 55-53
                    opFUN[5:1], // 52-48
                    // Byte 1
                    opFMT[3:0], // 47-44
                    mtWCZ,      // 43 WCZ
                    mtFCZ,      // 42 FCZ
                    1'b0,       // 41 SETBOT
                    1'b0,       // 40 CLRBOT
                    // Byte 0
                    1'b0,       // 39 SETEOT
                    1'b0,       // 38 CLREOT
                    1'b0,       // 37 SETTM
                    1'b0,       // 36 CLRTM
                    // Byte 3:0
                    mtDIRD[35:0]};// 35-0

   //
   // Debug Output
   //

   assign mtDEBUG = {state, 8'h00, 8'h00, 8'h00, mtWRCNT, mtRDCNT};

endmodule
