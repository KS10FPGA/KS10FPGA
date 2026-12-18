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
      input  wire          mtEAODTE,            // Enable abort on data transfer error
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
      output wire          mtSETFCE,            // Frame count error
      output logic [15: 0] mtCC,                // Check character
      output logic         mtTOGMC,             // Toggle maintenance clock (WRP0 and WRP4)
      input  wire          mtWRP0,              // Global write wrap-around (WRP0)
      input  wire          mtWRP1,              // Partial write wrap-around (WRP1)
      input  wire          mtWRP2,              // Formatter write wrap-around (WRP2)
      input  wire          mtWRP3,              // Formatter read wrap-around (WRP3)
      input  wire          mtWRP4,              // Global write wrap-around (WRP4)
      input  wire          mtCROCC,             // Cripple reception of OCC
      input  wire          mtILCC1,             // Illegal check character, one dead track
      input  wire          mtITM12,             // Illegal tape mark, two dead tracks
      input  wire          mtMMEOR,             // Maintenance mode end-of-record
      input  wire          mtFRMSTB,            // Maintenance frame strobe
      input  wire  [ 8: 0] mtFRMDAT,            // Maintenance frame {data[7:0], parity}
      output wire          mtSETCRC,            // CRC error
      output wire          mtSETVPE,            // Vertical parity error
      output wire          mtSETDTE,            // Drive timing error
      output wire          mtSETCSIMT,          // Correctable skew or illegal tape mark
      output wire          mtSETPEFLRC          // PE format error or LRC error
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
   // A frame of zeros with even parity would have no ones at all, which can't be
   // read back from an NRZI tape.  The formatter sets a data bit and the parity
   // bit instead.  The frame reads as 020 (octal).  See DSTUA TST163.
   //

   function [35:0] evzero(logic [35:0] d);
      evzero[35:28] = (d[35:28] == 0) ? 8'o020 : d[35:28];
      evzero[27:20] = (d[27:20] == 0) ? 8'o020 : d[27:20];
      evzero[19:12] = (d[19:12] == 0) ? 8'o020 : d[19:12];
      evzero[11: 4] = (d[11: 4] == 0) ? 8'o020 : d[11: 4];
      evzero[ 3: 0] = d[3:0];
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
                    stateWRAP      = 19,        // Formatter read wrap-around
                    stateWRAP0     = 20,        // Formatter read wrap-around, wait for a word
                    stateWRAP1     = 21,        // Formatter read wrap-around, wait for NPR
                    stateWWRAP     = 22,        // Write wrap-around
                    stateWWRAP0    = 23,        // Write wrap-around, send frames
                    stateWWRAP1    = 24,        // Write wrap-around, wait for NPR
                    stateMERR      = 25,        // Maintenance error, no tape motion
                    stateRDABT     = 26,        // Abort read on a data transfer error
                    stateRDGAP     = 27,        // Read forward, rest of the gap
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
   logic         cmdWRAP;               // Read in WRP3 maintenance mode
   logic         cmdWWRAP;              // Write in WRP0, WRP1, WRP2 or WRP4 maintenance mode
   logic         cmdWRP0;               // Write in WRP0 or WRP4 maintenance mode
   logic         cmdWRP4;               // Write in WRP4 maintenance mode
   logic         cmdMERR;               // Command that only makes a maintenance error
   logic         cmdWRP1;               // Write in WRP1 maintenance mode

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
             cmdWRAP <= 0;
             cmdWWRAP <= 0;
             cmdWRP0 <= 0;
             cmdWRP1 <= 0;
             cmdWRP4 <= 0;
             cmdMERR <= 0;
             mtPEND  <= 0;
             pendFUN <= 0;
             pendSS  <= 0;
             pendDEN <= 0;
             pendFMT <= 0;
          end
        else if ((state == stateIDLE) & (mtFUNGO | mtPEND))
          begin
             cmdFUN <= mtPEND ? pendFUN : mtFUN;
             //
             // A read-in preset always works on slave 0.  It clears the
             // slave select in MTTC, but that happens as the command starts,
             // so it isn't in mtSS yet.  DSTUA TST106 selects slave 7 first.
             //
             cmdSS  <= (mtPEND ? pendSS : mtSS) & {3{(mtPEND ? pendFUN : mtFUN) != `mtCS1_FUN_PRESET}};
             cmdDEN <= mtPEND ? pendDEN : mtDEN;
             cmdFMT <= mtPEND ? pendFMT : mtFMT;
             cmdWRAP <= mtWRP3 & (((mtPEND ? pendFUN : mtFUN) == `mtCS1_FUN_RDFWD) |
                                  ((mtPEND ? pendFUN : mtFUN) == `mtCS1_FUN_RDREV));
             cmdWWRAP <= (mtWRP0 | mtWRP1 | mtWRP2 | mtWRP4) & ((mtPEND ? pendFUN : mtFUN) == `mtCS1_FUN_WRFWD);
             cmdWRP0 <= mtWRP0 | mtWRP4;
             cmdWRP1 <= mtWRP1;
             cmdWRP4 <= mtWRP4;
             cmdMERR <= ((mtCROCC & ((mtPEND ? pendFUN : mtFUN) == `mtCS1_FUN_WRFWD)) |
                         ((mtWRP0 | mtITM12) & ((mtPEND ? pendFUN : mtFUN) == `mtCS1_FUN_WRTM)));
             mtPEND <= 0;
          end
        else if (mtINIT)
          mtPEND <= 0;
        else if (mtFUNGO & rewBUSY &
                 (mtFUN != `mtCS1_FUN_NOP) & (mtFUN != `mtCS1_FUN_DRVCLR))
          begin
             mtPEND  <= 1;
             pendFUN <= mtFUN;
             pendSS  <= mtSS & {3{mtFUN != `mtCS1_FUN_PRESET}};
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
   // Delay timer
   //

   logic [31: 0] mtACCLTIM;

   //
   // Timing parameters
   //

   localparam [31:0] mtACCLVAL = (0.0032000 * `CLKFRQ);   // Offset delay (3.2 ms)
   localparam [31:0] mtACCLWRB = (0.0525000 * `CLKFRQ);   // Write at BOT (52.5 ms)
   localparam [31:0] mtACCLRDB = (0.0065000 * `CLKFRQ);   // Read at BOT (6.5 ms)
   localparam [31:0] mtACCLRD  = (0.0006250 * `CLKFRQ);   // Read not at BOT (625 us)
   localparam [31:0] mtRDGAP   = (0.0006400 * `CLKFRQ);   // Read forward gap after ACCL (640 us)
   localparam [31:0] mtABTVAL  = (0.0005000 * `CLKFRQ);   // Aborted read (500 us)
   localparam [31:0] mtSDWNVAL = (0.0100000 * `CLKFRQ);   // Settle-down timer (10.0 ms)

   //
   // Frame rate in WRP0 and WRP4.  This is the TU77 data rate: 125 inches per second.
   //

   localparam [10:0] mtFRMNRZ  = (0.0000100 * `CLKFRQ);   //  800 BPI ( 10 us per frame)
   localparam [10:0] mtFRMPE   = (0.0000050 * `CLKFRQ);   // 1600 BPI (  5 us per frame)

   //
   // Bit positions in mtDIR
   //

   localparam int bREAD   = 63-32,
                  bINCFCW = 63-32,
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
        if (rst | (state == stateINIT) | (state == stateRDABT) | (mtWSTRB[3] & mtWRHI & mtCSLDATAI[bREADY]))
          mtREADY <= 1;
        else if ((state == stateWRITE    ) |
                 (state == stateREAD     ) |
                 (state == stateWRCHK    ) |
                 (state == stateSTARTEXEC))
          mtREADY <= 0;
     end

   //
   // Formatter read wrap-around (WRP3)
   //
   //  A read in this maintenance mode takes its frames from MTMR
   //  instead of from the tape.  The console is not involved: mtREADY stays
   //  asserted, so the console never sees a command and the tape image does
   //  not move.
   //
   //  Each frame increments the Frame Counter and is checked for parity.  Five
   //  frames (CORDMP) or four frames (COMPAT) make a word, which is written to
   //  memory with the same NPR cycle that a normal read uses.  Words are
   //  discarded once the word count is zero.  The operation ends when the
   //  program writes the maintenance mode end-of-record opcode (MMEOR) to
   //  MTMR.  A partial word at the end of the record is not transferred.
   //
   //  The program writes MMEOR and then clears MTMR right after the last
   //  frame, so MMEOR is latched until the last word has been transferred.
   //
   //  PE frames always have odd parity.
   //
   //  A read reverse gets the frames of each word last frame first, and the
   //  words last word first.  The Bus Address decrements.
   //
   //  An NRZI read reverse checks the CRC at the end of the record.  The record
   //  in MTMR has no CRC character, so this check always fails.  DSTUA TST26 and
   //  TST27 require the CRC error.  There is no check when the read reverse is
   //  looking for a bad track. See "NRZI error correction" below. The check
   //  is not done on a read forward because it is triggered by the CRC character.
   //  See TM03 Magnetic Tape Formatter Technical Manual Section 4.1.7.2.
   //
   //  See DSTUA TST14, TST17, TST20, TST22, TST23, TST25, TST26 and TST27.
   //

   logic [ 2: 0] wrapCNT;               // Frame in word
   logic [31: 0] wrapSHF;               // Previous frames in this word
   logic         wrapRDY;               // A word is ready to transfer
   logic         wrapEOR;               // MMEOR has been seen

   wire          wrapACT = (state == stateWRAP0) | (state == stateWRAP1);
   wire          wrapFRM = wrapACT & mtFRMSTB;
   wire          wrapEND = (wrapCNT == ((opFMT == `mtTC_FMT_COMPAT) ? 3'd3 : 3'd4));
   wire          wrapODD = !mtEVPAR | (opDEN == `mtTC_DEN_1600);

   wire          wrapREV = (opFUN == `mtCS1_FUN_RDREV);
   wire          wrapFIN = (state == stateWRAP0) & !wrapRDY & wrapEOR;

   wire          wrp4CRC;               // CRC error in WRP4
   wire          wrp4VPE;               // Vertical parity error in WRP4
   logic [ 1: 0] ecCYC;                 // NRZI error correction cycle

   //
   // Maintenance errors
   //
   //  These maintenance modes make the formatter see an error on the tape:
   //
   //    CROCC  Write forward    The drive never reports that it is occupied.
   //                            This sets DTE.
   //    WRP0   Write tape mark  Sets TM, CS/ITM and INC/VPE.
   //    ITM12  Write tape mark  Sets TM, CS/ITM and INC/VPE.  The LRC character
   //                            in MTMR is 146.
   //    ILCC1  Write forward    NRZI sets COR/CRC and PEF/LRC.
   //                            PE sets COR/CRC.  One dead track in MTCC.
   //    ITM12  Write forward    PE sets INC/VPE and PEF/LRC.  Two dead tracks
   //                            in MTCC.
   //
   //  The first three are done here.  The console is not involved and nothing is
   //  written to the tape image.  The other two are normal writes.  The errors
   //  are set at the end of the write, because the program can select the mode
   //  after the data has been written.
   //
   //  See DSTUA TST155, TST156, TST157, TST160 and TST161.
   //

   wire          merrEND = (state == stateMERR) & (mtACCLTIM == 0);
   wire          merrTM  = merrEND & (opFUN == `mtCS1_FUN_WRTM);
   wire          wrEND   = (state == stateWRITE0) & mtREADY;

   assign mtSETDTE    = merrEND & (opFUN == `mtCS1_FUN_WRFWD);
   assign mtSETCSIMT  = merrTM;
   assign mtSETPEFLRC = wrEND & ((mtILCC1 & (opDEN != `mtTC_DEN_1600)) |
                                 (mtITM12 & (opDEN == `mtTC_DEN_1600)));

   //
   // Tape parity
   //
   //  The tape image does not store parity.  The formatter remembers the parity
   //  of the last record that it wrote.  If the next operation on that slave is a
   //  read reverse, it reads that record, so the parity can be checked.  Other
   //  reads assume that the parity is correct.  PE always has odd parity.
   //
   //  With MTTC[EAODTE] the read stops at the first bad frame.  The console is
   //  told that the read was aborted and it moves the tape image over the record.
   //
   //  See DSTUA TST163 and TST171.
   //

   logic         parVAL;                // The last operation was a write
   logic         parEVN;                // The write had even parity
   logic [ 2: 0] parSS;                 // Slave that was written
   logic         cmdPERR;               // This read has the wrong parity
   logic         rdWRD;                 // This read has transferred a word

   wire          opEVN   = mtEVPAR & (opDEN != `mtTC_DEN_1600);
   wire  [35: 0] wrDATA  = opEVN ? evzero(mtDATAI) : mtDATAI;
   wire          rdSTB   = (state == stateREAD0) & !mtREADY & mtWRHI & mtWSTRB[3] & mtCSLDATAI[bSTB];
   wire          rdABT   = rdSTB & cmdPERR & mtEAODTE;
   wire          rdBAD   = rdABT | ((state == stateREAD0) & mtREADY & cmdPERR & rdWRD);

   always @(posedge clk)
     begin
        if (rst)
          begin
             parVAL  <= 0;
             parEVN  <= 0;
             parSS   <= 0;
             cmdPERR <= 0;
             rdWRD   <= 0;
          end
        else if (state == stateDECODE)
          begin
             parVAL  <= (opFUN == `mtCS1_FUN_WRFWD) & !cmdWWRAP & !cmdMERR;
             parEVN  <= opEVN;
             parSS   <= opSS;
             cmdPERR <= (opFUN == `mtCS1_FUN_RDREV) & !cmdWRAP & parVAL & (parSS == opSS) & (parEVN != opEVN);
             rdWRD   <= 0;
          end
        else if (rdSTB)
          rdWRD <= 1;
     end

   assign mtSETCRC = (wrapFIN & wrapREV & (opDEN != `mtTC_DEN_1600) & (ecCYC != 2)) | wrp4CRC | (wrEND & mtILCC1);
   assign mtSETVPE = ((wrapFRM & ((^mtFRMDAT) != wrapODD)) | wrp4VPE | merrTM |
                      (wrEND & mtITM12 & (opDEN == `mtTC_DEN_1600)) | rdBAD);

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | !wrapACT)
          begin
             wrapCNT <= 0;
             wrapSHF <= 0;
             wrapRDY <= 0;
             wrapEOR <= 0;
          end
        else
          begin
             if (mtMMEOR)
               wrapEOR <= 1;
             if (wrapFRM)
               begin
                  wrapCNT <= wrapEND ? 3'd0 : wrapCNT + 1'b1;
                  wrapSHF <= wrapREV ? {mtFRMDAT[8:1], wrapSHF[31:8]} :
                                       {wrapSHF[23:0], mtFRMDAT[8:1]};
               end
             if (wrapFRM & wrapEND)
               wrapRDY <= 1;
             else if (state == stateWRAP0)
               wrapRDY <= 0;
          end
     end

   //
   // Formatter write wrap-around (WRP2) and partial write wrap-around (WRP1)
   //
   //  A write forward in these maintenance modes puts its frames in the
   //  Maintenance Data Field of MTMR instead of on the tape.  The program steps
   //  the maintenance clock and reads each frame.  As with WRP3, the console is
   //  not involved and nothing is written to the tape image.
   //
   //  Each word is read from memory with an NPR cycle as soon as the previous
   //  word has been sent.  Each frame increments the Frame Counter.  Frames stop
   //  when the Frame Count is zero, or when the Word Count is zero and the last
   //  word has been sent.  The last frame then stays in MTMR.  The operation ends
   //  when the program writes MMEOR.  WRP0 and WRP4 are different.
   //  See below.
   //
   //  In NRZI mode, every maintenance clock cycle sends a frame.  The extra
   //  cycles for the CRC and LRC characters do nothing.
   //
   //  In PE mode, WRP2 shows the data before it is phase encoded.  The first
   //  cycle sends the first frame.  That frame stays there for the 84 cycles of
   //  the preamble (an extra character, forty zeros and a one, with two cycles
   //  each).  After that, two cycles send a frame.
   //
   //  In PE mode, WRP1 shows the data after it is phase encoded.  Each character
   //  takes two cycles: the character, then its complement.  The record is:
   //
   //    - an extra character
   //    - the preamble:  forty characters of zeros, one character of ones
   //    - the data frames
   //    - the postamble: one character of ones, forty characters of zeros
   //
   //  Only the data frames increment the Frame Counter.
   //
   //  The frames do not wait for ACCL.  DSTUA waits for ACCL to negate on a
   //  TU45, but on a TU77 it starts the maintenance clock as soon as GO is set.
   //  ACCL still negates after the normal delay.  See DSTUA SKIP16.
   //
   //  See DSTUA TST30, TST33, TST34 and TST36 (WRP2), and TST37, TST42, TST43
   //  and TST45 (WRP1).
   //

   logic [35: 0] wwrpWRD;               // Word that is being sent
   logic         wwrpVAL;               // wwrpWRD has frames to send
   logic [ 2: 0] wwrpCNT;               // Frame in word
   logic [ 6: 0] wwrpSKP;               // Clock cycles to skip before the next frame
   logic         wwrpREQ;               // Clock cycle seen
   logic         wwrpBEG;               // First frame has been sent
   logic         wwrpEOR;               // MMEOR has been seen
   logic [ 7: 0] wwrpDAT;               // Current frame

   localparam [1:0] wpePRE  = 0,        // Extra character and preamble
                    wpeDATA = 1,        // Data frames
                    wpePOST = 2,        // Postamble
                    wpeEND  = 3;        // Nothing more to send

   logic [10: 0] wrp0TIM;               // WRP0: frame rate timer
   logic [ 3: 0] wrp0CNT;               // WRP0: frames since MC toggled
   logic [ 8: 0] wrp0CRC;               // WRP0: CRC of the frames in this record
   logic [ 8: 0] wrp0GEN;               // WRP0: Write CRC generator

   logic [ 1: 0] wpeSEQ;                // WRP1 PE: part of record
   logic [ 6: 0] wpeCNT;                // WRP1 PE: cycle in preamble or postamble
   logic         wpeCMP;                // WRP1 PE: complement of data frame is next

   wire          wwrpACT = (state == stateWWRAP0) | (state == stateWWRAP1);
   wire          wwrpEND = (wwrpCNT == ((opFMT == `mtTC_FMT_COMPAT) ? 3'd3 : 3'd4));
   wire          wwrpODD = !mtEVPAR | (opDEN == `mtTC_DEN_1600);
   wire          wwrpPE1 = cmdWRP1 & (opDEN == `mtTC_DEN_1600);
   wire          wwrpRDY = wwrpVAL & !mtFCZ;                    // There is a frame to send
   wire          wwrpDON = !wwrpRDY & (mtWCZ | mtFCZ);          // All frames have been sent
   wire          wwrpSTP = (state == stateWWRAP0) & wwrpREQ & (wwrpRDY | wwrpDON |
                                                               (wwrpPE1 & ((wpeSEQ != wpeDATA) | wpeCMP)));
   wire          wwrpFRM = wwrpSTP & wwrpRDY & (wwrpPE1 ? ((wpeSEQ == wpeDATA) & !wpeCMP) : (wwrpSKP == 0));
   wire          wrp0RUN = cmdWRP0 & wwrpACT & (mtACCLTIM == 0);
   wire          wrp0STB = wrp0RUN & (wrp0TIM == 0);

   //
   // WRP1 PE: Characters that are not data frames, and the complements of the
   // data frames.
   //
   //  The extra character is sent as a character of zeros.  DSTUA does not
   //  check it.
   //

   wire          wpeSYM = wwrpSTP & wwrpPE1 & !wwrpFRM & (wpeSEQ != wpeEND);
   logic [ 8: 0] wpeMDF;

   always_comb
     begin
        case (wpeSEQ)
          wpePRE:  wpeMDF = (wpeCNT == 82) ? 9'o777 : (wpeCNT == 83) ? 9'o000 : {9{wpeCNT[0]}};
          wpeDATA: wpeMDF = wpeCMP ? ~mtMDF : 9'o777;
          default: wpeMDF = (wpeCNT == 1) ? 9'o000 : {9{wpeCNT[0]}};
        endcase
     end

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | !wwrpACT)
          begin
             wpeSEQ <= wpePRE;
             wpeCNT <= 0;
             wpeCMP <= 0;
          end
        else if (wwrpFRM & wwrpPE1)
          wpeCMP <= 1;
        else if (wpeSYM)
          case (wpeSEQ)
            wpePRE:
              begin
                 wpeCNT <= wpeCNT + 1'b1;
                 if (wpeCNT == 83)
                   wpeSEQ <= wpeDATA;
              end
            wpeDATA:
              if (wpeCMP)
                wpeCMP <= 0;
              else
                begin
                   wpeSEQ <= wpePOST;           // Sends the first postamble character
                   wpeCNT <= 1;
                end
            default:
              begin
                 wpeCNT <= wpeCNT + 1'b1;
                 if (wpeCNT == 81)
                   wpeSEQ <= wpeEND;
              end
          endcase
     end

   always_comb
     begin
        case (wwrpCNT)
          0:       wwrpDAT = wwrpWRD[35:28];
          1:       wwrpDAT = wwrpWRD[27:20];
          2:       wwrpDAT = wwrpWRD[19:12];
          3:       wwrpDAT = wwrpWRD[11: 4];
          default: wwrpDAT = {4'b0, wwrpWRD[3:0]};
        endcase
     end

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | !wwrpACT)
          begin
             wwrpWRD <= 0;
             wwrpVAL <= 0;
             wwrpCNT <= 0;
             wwrpSKP <= 0;
             wwrpREQ <= 0;
             wwrpBEG <= 0;
             wwrpEOR <= 0;
          end
        else
          begin
             if (mtMMEOR)
               wwrpEOR <= 1;

             // Hold the clock cycle while a word is being read from memory

             if (cmdWRP0 ? wrp0STB : mtFRMSTB)
               wwrpREQ <= 1;
             else if (wwrpSTP)
               wwrpREQ <= 0;

             if ((state == stateWWRAP1) & mtACKI)
               begin
                  wwrpWRD <= mtDATAI;
                  wwrpVAL <= 1;
               end
             else if (wwrpFRM)
               begin
                  wwrpCNT <= wwrpEND ? 3'd0 : wwrpCNT + 1'b1;
                  wwrpVAL <= !wwrpEND;
                  wwrpBEG <= 1;
                  if ((opDEN == `mtTC_DEN_1600) & !cmdWRP0 & !cmdWRP1)
                    wwrpSKP <= wwrpBEG ? 7'd1 : 7'd85;
               end
             else if (wwrpSTP & wwrpRDY & (wwrpSKP != 0))
               wwrpSKP <= wwrpSKP - 1'b1;
          end
     end

   //
   // Global write wrap-arounds (WRP0 and WRP4)
   //
   //  The formatter runs at the data rate and the program just watches MTMR.
   //  The frames are timed here.  The TM03 shows every ninth frame in the
   //  Maintenance Data Field and toggles MC each time that it does.  The
   //  operation ends by itself when all of the frames have been sent.
   //
   //  The first frame is sent after the acceleration delay of a tape that
   //  isn't at BOT.  The program needs that time to get to the loop that reads
   //  MTMR.  It reads MTMR a fixed number of times and the whole record must be
   //  over by then, so the longer write delays are not used.
   //
   //  In NRZI the CRC generator sees every frame and the CRC character is left
   //  in the Check Character Register (MTCC).  MTCC[8] is the parity bit and
   //  MTCC[7:0] are the data bits.  MTCC is zero after a PE operation because
   //  there are no dead tracks.
   //
   //  WRP4 does the same as WRP0, but the write CRC generator is not clocked.
   //  It still holds the CRC of the last WRP0 record and that is the CRC
   //  character that is sent.  The formatter sets a CRC error when the CRC of
   //  the frames doesn't agree with it.  A Massbus INIT clears the generator,
   //  but a drive clear doesn't.
   //
   //  The frames in WRP4 have the wrong parity.  The TM03 manuals don't say so,
   //  but $WRP4 allows vertical parity errors and, unlike $WRP0, it doesn't check
   //  the parity of the frames.  The error correction that TST70 tests can't work
   //  otherwise: changing one data track would change the parity track too.
   //
   //  See DSTUA TST56, TST61, TST62 and TST64 ($WRP0, $GOCRC), TST65 and TST66
   //  ($WRP4), and TST70.
   //

   wire          wrp0SHO = cmdWRP0 & wwrpFRM & (wrp0CNT == 8);
   wire          wrp0DON = cmdWRP0 & wwrpSTP & wwrpDON;

   //
   // NRZI CRC generator.  Bit 8 is the parity bit.
   //

   function [8:0] crcshf(logic [8:0] d);
      crcshf = {1'b0, d[8:1]} ^ (d[0] ? 9'o474 : 9'o000);
   endfunction

   //
   // NRZI error correction
   //
   //  The formatter corrects one bad track in an NRZI record in three cycles:
   //
   //  1.  A forward pass gets a CRC error.  The Error Pattern Register (EPR)
   //      is a second CRC register that only sees the vertical parity errors.
   //
   //  2.  A read reverse follows.  The EPR is shifted until it agrees with
   //      the difference between the CRC of the frames and the CRC character.
   //      The number of shifts is the bad track.  There is more than one bad
   //      track when nine tries find nothing.  There is no CRC error in this
   //      cycle.
   //
   //  3.  A forward pass follows.  The bad track is complemented in every frame
   //      that has a vertical parity error.  If no track was found then nothing
   //      is corrected and the pass gets a CRC error again.
   //
   //  A Massbus INIT or any other sequence of operations ends the correction.
   //  A drive clear doesn't.
   //
   //  The EPR can't find the track when the errors cancel in the CRC.  This
   //  happens when every frame is bad and the record is a multiple of 68 frames.
   //
   //  Only WRP4 starts this.  The console checks the records on a real tape
   //  image.
   //
   //  See TM03 Magnetic Tape Formatter Technical Manual Section 4.2.8.3 and
   //  DSTUA TST70.
   //

   logic [ 8: 0] wrp0EPR;               // Error pattern of this record
   logic         wrp0BAD;               // Uncorrected vertical parity error in this record
   logic [ 8: 0] ecEPR;                 // Error Pattern Register
   logic [ 8: 0] ecSYN;                 // CRC difference
   logic [ 8: 0] ecTRK;                 // Bad track.  Zero if there is none.
   logic         ecFND;                 // Bad track has been found

   wire          wrp4NRZ = cmdWRP4 & (opDEN != `mtTC_DEN_1600);
   wire  [ 8: 0] wrp0SND = {(^wwrpDAT) ^ wwrpODD ^ wrp4NRZ, wwrpDAT};  // Frame that is sent
   wire          wrp0VPE = ((^wrp0SND) != wwrpODD);                    // Vertical parity error
   wire          wrp0FIX = wrp0VPE & (ecCYC == 3) & ecFND;             // Correct this frame
   wire  [ 8: 0] wrp0RCV = wrp0SND ^ (wrp0FIX ? ecTRK : 9'b0);         // Frame that is received

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          begin
             ecCYC <= 0;
             ecEPR <= 0;
             ecSYN <= 0;
             ecTRK <= 0;
             ecFND <= 0;
          end
        else if (state == stateDECODE)
          begin
             if ((ecCYC == 1) & ((opFUN == `mtCS1_FUN_RDREV) | (opFUN == `mtCS1_FUN_SPCREV)))
               begin
                  ecCYC <= 2;
                  ecTRK <= 9'o400;
                  ecFND <= 0;
               end
             else if ((ecCYC == 2) & cmdWRP4 & cmdWWRAP)
               ecCYC <= 3;
             else
               ecCYC <= 0;
          end
        else if (wrp4CRC & (ecCYC != 3))
          begin
             ecCYC <= 1;
             ecEPR <= wrp0EPR;
             ecSYN <= wrp0CRC ^ wrp0GEN;
          end
        else if ((ecCYC == 2) & !ecFND & (ecTRK != 0))
          begin
             if (ecEPR == ecSYN)
               ecFND <= 1;
             else
               begin
                  ecEPR <= crcshf(ecEPR);
                  ecTRK <= ecTRK >> 1;
               end
          end
     end


   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | !wwrpACT)
          begin
             wrp0TIM <= 0;
             wrp0CNT <= 0;
             wrp0CRC <= 0;
             wrp0EPR <= 0;
             wrp0BAD <= 0;
             mtTOGMC <= 0;
          end
        else
          begin
             mtTOGMC <= wrp0SHO;
             if (wrp0STB)
               wrp0TIM <= (opDEN == `mtTC_DEN_1600) ? mtFRMPE - 1'b1 : mtFRMNRZ - 1'b1;
             else if (wrp0RUN)
               wrp0TIM <= wrp0TIM - 1'b1;
             if (cmdWRP0 & wwrpFRM)
               begin
                  wrp0CNT <= (wrp0CNT == 8) ? 4'd0 : wrp0CNT + 1'b1;
                  wrp0CRC <= crcshf(wrp0CRC ^ wrp0RCV);
                  wrp0EPR <= crcshf(wrp0EPR ^ {wrp0VPE, 8'b0});
                  wrp0BAD <= wrp0BAD | (wrp0VPE & !wrp0FIX);
               end
          end
     end

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | (state == stateDECODE))
          mtCC <= 0;
        else if (wrp0DON & (opDEN != `mtTC_DEN_1600))
          mtCC <= {7'b0, (cmdWRP4 ? wrp0GEN : wrp0CRC) ^ 9'o727};
        else if (wrEND & (opDEN == `mtTC_DEN_1600) & (mtILCC1 | mtITM12))
          mtCC <= mtILCC1 ? 16'o002 : 16'o046;          // Dead tracks
     end

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          wrp0GEN <= 0;
        else if (wrp0DON & !cmdWRP4 & (opDEN != `mtTC_DEN_1600))
          wrp0GEN <= wrp0CRC;
     end

   assign wrp4CRC = wrp0DON & wrp4NRZ & (wrp0CRC != wrp0GEN);
   assign wrp4VPE = wrp0DON & wrp4NRZ & wrp0BAD;

   //
   // mtDIR[INCFC] - Increment Frame Count
   //
   //  The console software sets this bit to increment the Frame Counter
   //  The FPGA resets this bit after reading.
   //
   //  The formatter wrap-arounds also increment the Frame Counter.
   //

   //  mtDIR[INCFCW], which the console writes in bit 63, increments the
   //  Frame Counter once for each frame of a word: five times in CORDMP and
   //  four times in COMPAT.  One write instead of five lets the console keep
   //  up with 1600 BPI, where a word lasts 25 us.  Bit 63 reads as
   //  mtDIR[READ].  See DSTUA TST142.
   //

   logic [2:0] incfcCNT;

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          incfcCNT <= 0;
        else if (mtWRHI & mtWSTRB[3] & mtCSLDATAI[bINCFCW])
          incfcCNT <= (opFMT == `mtTC_FMT_COMPAT) ? 3'd4 : 3'd5;
        else if (incfcCNT != 0)
          incfcCNT <= incfcCNT - 1'b1;
     end

   always @(posedge clk)
     begin
        if (rst | mtINIT)
          mtINCFC <= 0;
        else
          mtINCFC <= ((mtWRHI & mtWSTRB[3] & mtCSLDATAI[bINCFC]) | wrapFRM | wwrpFRM |
                      (incfcCNT != 0));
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
   //  The FPGA only sets it for a tape mark in a maintenance mode.
   //

   always @(posedge clk)
     begin
        if (rst | mtINIT | mtDRVCLR | mtWRHI & mtWSTRB[0] & mtCSLDATAI[bCLRTM])
          mtTM <= 0;
        else if ((mtWRHI & mtWSTRB[0] & mtCSLDATAI[bSETTM]) | merrTM)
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
        else if (wrapFRM & wrapEND & wrapREV)
          mtDATAO <= {mtFRMDAT[8:1], wrapSHF[31:8],
                      (opFMT == `mtTC_FMT_COMPAT) ? 4'b0 : wrapSHF[3:0]};
        else if (wrapFRM & wrapEND)
          mtDATAO <= (opFMT == `mtTC_FMT_COMPAT) ? {wrapSHF[23:0], mtFRMDAT[8:1], 4'b0} :
                                                   {wrapSHF[31:0], mtFRMDAT[4:1]};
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
   logic         wrLAST;                // No more words to write
   logic [35: 0] mtDIRD;                // Data from tape controller to console processor
   logic [15: 0] mtRDCNT;               // Read counter
   logic [15: 0] mtWRCNT;               // Write counter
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
             wrLAST    <= 0;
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
                             //
                             // A command that only makes a maintenance error
                             // doesn't move the tape, so it doesn't wait for
                             // settle down.  DSTUA TST155 allows 10 ms.
                             //
                             if (mtWRL)
                               state <= stateDONE;
                             else if (mtSDWN & !mtFWD & !cmdMERR)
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
                           state     <= cmdWWRAP ? stateWWRAP : cmdMERR ? stateMERR : stateACCL;
                           case (opFUN)
                             `mtCS1_FUN_WRFWD:
                               mtACCLTIM <= cmdWRP0 ? mtACCLRD : opBOT ? mtACCLWRB : mtACCLVAL;
                             `mtCS1_FUN_RDFWD,
                             `mtCS1_FUN_WRCHKFWD:
                               mtACCLTIM <= opBOT ? mtACCLRDB : mtACCLRD;
                             `mtCS1_FUN_RDREV,
                             `mtCS1_FUN_WRCHKREV:
                               mtACCLTIM <= mtACCLRD;
                             default:
                               mtACCLTIM <= mtACCLVAL;
                           endcase
                           if (cmdMERR)
                             mtACCLTIM <= mtACCLRD;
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
                        `mtCS1_FUN_RDFWD:
                          begin
                             mtACCLTIM <= mtRDGAP;
                             state     <= cmdWRAP ? stateWRAP : stateRDGAP;
                          end
                        `mtCS1_FUN_RDREV:
                          begin
                             state <= cmdWRAP ? stateWRAP : stateREAD;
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
               // stateRDGAP
               //  Read forward: the rest of the gap before the first frame.
               //
               //  DSTUA times a read from GO until the frame counter moves.
               //  A TU77 takes 4.78 to 5.08 ms for a forward read: that is
               //  the overlap of the TST133 and TST135 limits.  ACCL must clear
               //  within 775 us (TST126), and the console waits for the gap
               //  after ACCL clears, but a board measured 4.29 ms in all.  This
               //  adds the difference so that the total is about 4.93 ms.
               //
               //  A read reverse doesn't wait: TST132 and TST134 allow 4.12 to
               //  4.79 ms.
               //

               stateRDGAP:
                 if (mtACCLTIM == 0)
                   state <= stateREAD;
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
                         mtDIRD <= wrDATA;      // endian swap here
                         wrLAST <= mtWCZ | mtFCZ;
                         // The NPR after the last word only tells the software
                         // that the transfer is done.  It is not written to tape.
                         if (!mtWCZ & !mtFCZ)
                           mtMDF <= mtMDF ^ parity(wrDATA, opFMT, mtEVPAR);
                         state  <= stateWRITE2;
                      end
                 end

               //
               // stateWRITE2
               //
               //  Wait for software to negate mtSTB
               //
               //  After the last word, only READY ends the write.  The
               //  software writes BOT and EOT to mtDIR before it writes READY.
               //  Those writes have STB negated but they don't ask for another
               //  word.  If they started another NPR, READY could arrive during
               //  it and this state would wait for STB forever.
               //

               stateWRITE2:
                 begin
                    if (mtREADY)
                      begin
                         mtSTB  <= 0;
                         mtDIRD <= 0;
                         state  <= stateWRITE0;
                      end
                    else if (!wrLAST & mtWRHI & mtWSTRB[3] & !mtCSLDATAI[bSTB] & !rewDONE)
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
                    else if (rdABT)
                      begin
                         mtACCLTIM <= mtABTVAL;
                         state     <= stateRDABT;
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
               // stateRDABT
               //  A read was aborted by a data transfer error.  READY tells the
               //  console to stop.  Wait for it to finish with this command.
               //

               stateRDABT:
                 if (mtACCLTIM == 0)
                   state <= stateDONE;
                 else
                   mtACCLTIM <= mtACCLTIM - 1'b1;

               //
               // stateMERR
               //  Command that only makes a maintenance error
               //

               stateMERR:
                 begin
                    mtFWD <= 1;
                    if (mtACCLTIM == 0)
                      begin
                         mtACCL <= 0;
                         if (opFUN == `mtCS1_FUN_WRTM)
                           mtATA <= 1;
                         if (mtITM12)
                           mtMDF <= 9'o146;
                         state <= stateDONE;
                      end
                    else
                      mtACCLTIM <= mtACCLTIM - 1'b1;
                 end

               //
               // stateWRAP
               //  Formatter read wrap-around (WRP3)
               //

               stateWRAP:
                 begin
                    mtNPRO <= 1;
                    mtMDF  <= 0;
                    mtFWD  <= !wrapREV;
                    state  <= stateWRAP0;
                 end

               //
               // stateWRAP0
               //  Wait for a word from MTMR or for the end-of-record.
               //
               //  This is a loop destination
               //

               stateWRAP0:
                 begin
                    mtDECBA <= 0;
                    mtINCBA <= 0;
                    mtINCWC <= 0;
                    if (wrapRDY)
                      begin
                         if (!mtWCZ)
                           begin
                              mtREQO <= 1;
                              state  <= stateWRAP1;
                           end
                      end
                    else if (wrapFIN)
                      state <= stateDONE;
                 end

               //
               // stateWRAP1
               //
               //  Wait for NPR ACK.
               //  Modify the Base Address Register and increment the Word
               //  Count Register.
               //  Loop
               //

               stateWRAP1:
                 if (mtACKI)
                   begin
                      mtREQO  <= 0;
                      mtDECBA <= wrapREV;
                      mtINCBA <= !wrapREV;
                      mtINCWC <= 1;
                      state   <= stateWRAP0;
                   end

               //
               // stateWWRAP
               //  Formatter (WRP2), partial (WRP1) and global (WRP0 and
               //  WRP4) write wrap-around
               //

               stateWWRAP:
                 begin
                    mtNPRO <= 0;
                    mtMDF  <= 0;
                    mtFWD  <= 1;
                    state  <= stateWWRAP0;
                 end

               //
               // stateWWRAP0
               //  Send frames to MTMR.  Start an NPR cycle to read the next word
               //  from memory when one is needed.
               //
               //  This is a loop destination
               //

               stateWWRAP0:
                 begin
                    mtINCBA <= 0;
                    mtINCWC <= 0;
                    if (mtACCLTIM == 0)
                      mtACCL <= 0;
                    else
                      mtACCLTIM <= mtACCLTIM - 1'b1;
                    if (wwrpFRM & cmdWRP0)
                      begin
                         if (wrp0SHO)
                           mtMDF <= {wrp0RCV[7:0], wrp0RCV[8]};
                      end
                    else if (wwrpFRM)
                      mtMDF <= {wwrpDAT, (^wwrpDAT) ^ wwrpODD};
                    else if (wpeSYM)
                      mtMDF <= wpeMDF;
                    else if (wwrpEOR | wrp0DON)
                      state <= stateDONE;
                    else if (!wwrpVAL & !mtWCZ & !mtFCZ)
                      begin
                         mtREQO <= 1;
                         state  <= stateWWRAP1;
                      end
                 end

               //
               // stateWWRAP1
               //
               //  Wait for NPR ACK.
               //  Increment the Base Address Register and the Word Count
               //  Register.
               //  Loop
               //

               stateWWRAP1:
                 if (mtACKI)
                   begin
                      mtREQO  <= 0;
                      mtINCBA <= 1;
                      mtINCWC <= 1;
                      state   <= stateWWRAP0;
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
