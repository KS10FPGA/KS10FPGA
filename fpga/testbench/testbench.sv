////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor Testbench
//
// Brief
//   KS-10 FPGA Test Bench
//
// File
//   testbench.sv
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

`include "uart.vh"

`define STRLEN 80
`define STRDEF 0:`STRLEN*8-1

//
// DSRMB test and drive selection (see test_dsrmb.vh). Override with
// "make DIAG=DSRMB DSRMB_TEST=1 DSRMB_DRIVE=1 ..." to select another
// test or drive.
//

`ifndef DSRMB_TEST
`define DSRMB_TEST "10"
`endif

`ifndef DSRMB_DRIVE
`define DSRMB_DRIVE "2"
`endif

//
// Default starting address (SMMON)
//

`ifndef RPBOOT_UNIT
 `define RPBOOT_UNIT 36'o000000_000002
`endif

//
// Delay (ns) between an Expect() match and the response.  The default
// suits the normal CPU speed; slow runs (e.g. PAGE_FAIL_TEST) need more
// or the diagnostic discards the reply while it is still flushing output.
//

`ifndef SIM_EXPECT_DELAY
 `define SIM_EXPECT_DELAY 100000
`endif

`ifndef STARTADDR
 `define STARTADDR 18'o020000
`endif

//
// Default breakpoint settings
//

`ifndef valBRAR0
 `define valBRAR0 36'o000000_000000
`endif

`ifndef valBRMR0
 `define valBRMR0 36'o000000_000000
`endif

`ifndef valBRAR1
 `define valBRAR1 36'o000000_000000
`endif

`ifndef valBRMR1
 `define valBRMR1 36'o000000_000000
`endif

`ifndef valBRAR2
 `define valBRAR2 36'o000000_000000
`endif

`ifndef valBRMR2
 `define valBRMR2 36'o000000_000000
`endif

`ifndef valBRAR3
 `define valBRAR3 36'o000000_000000
`endif

`ifndef valBRMR3
 `define valBRMR3 36'o000000_000000
`endif

module testbench;

   //
   // Front Panel
   //

   wire         SW_RESET_N;      // Reset switch
   wire         SW_BOOT_N;       // Boot switch
   wire         SW_HALT_N;       // Halt switch
   wire         LED_PWR_N;       // Power LED
   wire         LED_RESET_N;     // Reset LED
   wire         LED_BOOT_N;      // Boot LED
   wire         LED_HALT_N;      // Halt LED
   wire         SPARE0;          // Spare
   wire         SPARE1;          // Spare
   wire         SPARE2;          // Spare

   //
   // External SD Card array
   //

   wire         ESD_SCLK;        // Serial clock
   wire         ESD_DI;          // Serial data in
   wire         ESD_DO;          // Serial data out
   wire         ESD_CS_N;        // Serial data chip select
   wire         ESD_RST_N;       // Serial config reset
   wire         ESD_RD_N;        // Serial config data read
   wire         ESD_WR_N;        // Serial config data write
   wire [ 4: 0] ESD_ADDR;        // Serial config data address
   wire         ESD_DIO;         // Serial config data

   //
   // AXI Bus
   //

   reg  [ 7: 0] axiAWADDR;       // Write address
   reg          axiAWVALID;      // Write address valid
   reg  [ 2: 0] axiAWPROT;       // Write protections
   wire         axiAWREADY;      // Write address ready
   reg  [31: 0] axiWDATA;        // Write data
   reg  [ 3: 0] axiWSTRB;        // Write data strobe
   reg          axiWVALID;       // Write data valid
   wire         axiWREADY;       // Write data ready
   reg  [ 7: 0] axiARADDR;       // Read  address
   reg          axiARVALID;      // Read  address valid
   reg [ 2: 0]  axiARPROT;       // Read  protections
   wire         axiARREADY;      // Read  address ready
   wire [31: 0] axiRDATA;        // Read  data
   wire [ 1: 0] axiRRESP;        // Read  data response
   wire         axiRVALID;       // Read  data valid
   reg          axiRREADY;       // Read  data ready
   wire [ 1: 0] axiBRESP;        // Write response
   wire         axiBVALID;       // Write response valid
   wire         axiBREADY = 1;   // Write response ready

   //
   // Console Interfaces
   //

   wire [ 7:0] RP_LEDS;         // RPXX Leds

   //
   // DZ11 Serial Interface
   //

   wire [ 7: 0] DZ_TXD;         // DZ11 RS-232 Received Data
   wire [ 7: 0] DZ_RXD = 8'hff; // DZ11 RS-232 Transmitted Data
   wire [ 7: 0] DZ_DTR;         // DZ11 RS-232 Data Terminal Ready

   //
   // LP26 Serial Interface
   //

   wire LP_TXD;                 // LP26 RS-232 Received Data
   wire LP_RXD = 1'b1;          // LP26 RS-232 Transmitted Data

   //
   // RH11 Secure Digital Interface
   //

   wire         sdCD_N = 0;      // SD Card Detect
   wire         SD_MISO;         // SD Data In
   wire         SD_MOSI;         // SD Data Out
   wire         SD_SCLK;         // SD Clock
   wire         SD_SS_N;         // SD Chip Select

   //
   // SSRAM
   //

`ifdef SSRAMx36
   wire         SSRAM_CLK;      // SSRAM Clock
   wire         SSRAM_WE_N;     // SSRAM Write
   wire [19: 0] SSRAM_A;        // SSRAM Address Bus
   wire [35: 0] SSRAM_D;        // SSRAM Data Bus
   wire         SSRAM_ADV;      // SSRAM Advance
`else
   wire         SSRAM_CLK;      // SSRAM Clock
   wire         SSRAM_WE_N;     // SSRAM Write
   wire [21: 0] SSRAM_A;        // SSRAM Address Bus
   wire [17: 0] SSRAM_D;        // SSRAM Data Bus
   wire         SSRAM_ADV;      // SSRAM Advance
`endif

   //
   // MT Debug
   //

   wire [63: 0] mtDIRO;

   //
   // DE10 Nano Interfaces
   //

   wire [ 1: 0] KEY;            // KEY
   wire [ 3: 0] SW;             // SW

   //
   // CPU Clock and Reset
   //

   wire         cpuCLK;
   wire         cpuRST;

   //
   // 50 MHz clock generator
   //
   // Details
   //  Clock is inverted every 10.0 ns
   //

   reg clk;                  // Memory Clock
   initial
     begin
        clk <= 0;
        forever
          begin
             #10.0 clk <= 0;
             #10.0 clk <= 1;
          end
     end

   //
   // Synchronous reset
   //

   integer rstcnt = 0;
   reg rst = 1;

   always @(posedge clk)
     begin
        if (rst)
          begin
             if (rstcnt == 16)
               begin
                  rst <= 0;
                  $display("[%11.3f] KS10: Negating Reset", $time/1.0e3);
               end
             else
               rstcnt = rstcnt + 1;
          end
     end

   //
   // Control/Status Register Definitions
   //

   localparam [ 0:31] statRESET     = 32'h00000001,
                      statINTR      = 32'h00000002,
                      statCACHEEN   = 32'h00000004,
                      statTRAPEN    = 32'h00000008,
                      statTIMEREN   = 32'h00000010,
                      statEXEC      = 32'h00000020,
                      statCONT      = 32'h00000040,
                      statRUN       = 32'h00000080,
                      statHALT      = 32'h00000100,
                      statNXMNXD    = 32'h00000200,
                      statGO        = 32'h00010000;

   //
   // KS10 speed.  Define SIM_KSSPEED to run the CPU at KS10 speed.
   //

`ifdef SIM_KSSPEED
   localparam [ 0:31] statKSSPEED   = 32'h00000400;
`else
   localparam [ 0:31] statKSSPEED   = 0;
`endif

   //
   // Memory limit.  Define SIM_MEM512K to limit memory to 512K words, as
   // on a real KS10 (cp --memsize=512k).
   //

`ifdef SIM_MEM512K
   localparam [ 0:31] statMEM512K   = 32'h00000800;
`else
   localparam [ 0:31] statMEM512K   = 0;
`endif

   localparam [ 0:35] valREGCIR     = {18'o254000, `STARTADDR};

   //
   // Register Addresses from Console Interface
   //

   localparam [31: 0] addrREGADDR   = 32'h4000_0000,
                      addrREGDATA   = 32'h4000_0008,
                      addrREGCIR    = 32'h4000_0010,
                      addrREGSTATUS = 32'h4000_0018,
                      addrREGDZCCR  = 32'h4000_001c,
                      addrREGLPCCR  = 32'h4000_0020,
                      addrREGRPCCR  = 32'h4000_0024,
                      addrREGMTCCR  = 32'h4000_0028,
                      addrREGDPCCR  = 32'h4000_002c,
                      addrREGCKMCCR = 32'h4000_0030,
                      addrDITR      = 32'h4000_0050,
                      addrPCIR      = 32'h4000_0058,
                      addrMTDIR     = 32'h4000_0060,
                      addrMTDEBUG   = 32'h4000_0068,
                      addrRPDEBUG   = 32'h4000_0070,
                      addrBRAR0     = 32'h4000_0080,
                      addrBRMR0     = 32'h4000_0088,
                      addrBRAR1     = 32'h4000_0090,
                      addrBRMR1     = 32'h4000_0098,
                      addrBRAR2     = 32'h4000_00a0,
                      addrBRMR2     = 32'h4000_00a8,
                      addrBRAR3     = 32'h4000_00b0,
                      addrBRMR3     = 32'h4000_00b8,
                      addrVERSION   = 32'h4000_00f8;

   //
   // KS10 Addresses
   //

   localparam [18:35] addrSWITCH    = 18'o000030,
                      addrKASW      = 18'o000031,
                      addrCIN       = 18'o000032,
                      addrCOUT      = 18'o000033,
                      addrKIN       = 18'o000034,
                      addrKOUT      = 18'o000035,
                      addrRHBASE    = 18'o000036,
                      addrRHUNIT    = 18'o000037,
                      addrMTPARAM   = 18'o000040;

   //
   // Halt Status
   //

   reg [0:35] haltStatus;
   reg [0:35] haltAddr;

   //
   // Line buffer for expect()
   //

   reg [`STRDEF] inBuf;
   reg [`STRDEF] outBuf;

   //
   // Semaphore to control access to console registers
   // This ensures that the CTY and MT don't collide
   //

   semaphore key;

`include "conio.sv"

   //
   // Print Halt Status Block
   //

   task printHaltStatusBlock;
      input [18:35] address;
      reg   [ 0:35] temp;
      begin
         conREADMEMP(address +  0, temp);
         $display("[%11.3f] KS10:   MAG is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  1, temp);
         $display("[%11.3f] KS10:   PC  is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  2, temp);
         $display("[%11.3f] KS10:   HR  is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  3, temp);
         $display("[%11.3f] KS10:   AR  is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  4, temp);
         $display("[%11.3f] KS10:   ARX is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  5, temp);
         $display("[%11.3f] KS10:   BR  is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  6, temp);
         $display("[%11.3f] KS10:   BRX is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  7, temp);
         $display("[%11.3f] KS10:   ONE is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  8, temp);
         $display("[%11.3f] KS10:   EBR is %012o", $time/1.0e3, temp);
         conREADMEMP(address +  9, temp);
         $display("[%11.3f] KS10:   UBR is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 10, temp);
         $display("[%11.3f] KS10:   MSK is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 11, temp);
         $display("[%11.3f] KS10:   FLG is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 12, temp);
         $display("[%11.3f] KS10:   PI  is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 13, temp);
         $display("[%11.3f] KS10:   X1  is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 14, temp);
         $display("[%11.3f] KS10:   TO  is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 15, temp);
         $display("[%11.3f] KS10:   T1  is %012o", $time/1.0e3, temp);
         conREADMEMP(address + 16, temp);
         $display("[%11.3f] KS10:   VMA is %012o", $time/1.0e3, temp);
      end
   endtask

   //
   // Print Halt Status Word
   //

   task printHaltStatus;
      begin
         conREADMEMP(0, haltStatus);
         conREADMEMP(1, haltAddr);
         case (haltStatus[24:35])
           12'o0000 : $display("[%11.3f] KS10: Halt Status: Microcode Startup", $time/1.0e3);
           12'o0001 : $display("[%11.3f] KS10: Halt Status: Halt Instruction", $time/1.0e3);
           12'o0002 : $display("[%11.3f] KS10: Halt Status: Console Halt", $time/1.0e3);
           12'o0100 : $display("[%11.3f] KS10: Halt Status: IO Page Failure", $time/1.0e3);
           12'o0101 : $display("[%11.3f] KS10: Halt Status: Illegal Interrupt Instruction", $time/1.0e3);
           12'o0102 : $display("[%11.3f] KS10: Halt Status: Pointer to Unibus Vector is zero", $time/1.0e3);
           12'o1000 : $display("[%11.3f] KS10: Halt Status: Illegal Microcode Dispatch", $time/1.0e3);
           12'o1005 : $display("[%11.3f] KS10: Halt Status: Microcode Startup Check Failed", $time/1.0e3);
           default  : $display("[%11.3f] KS10: Halt Status: Unknown Halt Cause", $time/1.0e3);
         endcase
         if (haltStatus[24:35] != 0)
           begin
              $display("[%11.3f] KS10: Halt Address: %06o", $time/1.0e3, haltAddr[18:35]);
              printHaltStatusBlock(18'o376000);
           end
      end
   endtask

   //
   // This function left justifies a string
   //

   function [`STRDEF] ljstr;
      input [`STRDEF] s;
      begin
         while (s[0:7] == 0)
           s = s << 8;
         ljstr = s;
      end
   endfunction

   //
   // This function returns true if the console output buffer ends with the
   // pattern string.  Strings are right justified and zero padded.
   //

   function ctyMatch;
      input [`STRDEF] buffer;
      input [`STRDEF] pattern;
      reg   [`STRDEF] mask;
      begin
         mask = 0;
         while ((pattern & ~mask) != 0)
           mask = {mask, 8'hff};
         ctyMatch = ((buffer & mask) == pattern);
      end
   endfunction

   //
   // This task polls the console output register.  When the VALID bit is
   // asserted, a character is present.  When the character has been read, the
   // valid bit is cleared.
   //

   task getchar;
      input  integer fd;
      reg    [ 0:35] temp;
      begin
         conREADMEM(addrCOUT, temp);
         if (temp[27])
           begin
              if ((temp[28:35] >= 8'h20) && (temp[28:35] < 8'h7f))
                begin
                   $display("[%11.3f] KS10: CTY Output: \"%s\"", $time/1.0e3,
                            temp[28:35]);
                   $fwrite(fd, "%s", temp[28:35]);
                   inBuf = {inBuf, temp[28:35]};
`ifdef STOP_ON_CTY
                   if (ctyMatch(inBuf, `STOP_ON_CTY))
                     begin
                        $fflush(fd);
                        $display("[%11.3f] KS10: CTY output matched \"%s\".  Stopping.",
                                 $time/1.0e3, `STOP_ON_CTY);
                        $stop;
                     end
`endif
                end
              else if ((temp[28:35] == 8'h0a) || (temp[28:35] == 8'h0d))
                begin
                   $display("[%11.3f] KS10: CTY Output: \"<%02x>\"",
                            $time/1.0e3, temp[28:35]);
                   $fwrite(fd, "%s", temp[28:35]);
                   inBuf = 0;
                end
              else
                begin
                   $display("[%11.3f] KS10: CTY Output: \"<%02x>\"",
                            $time/1.0e3, temp[28:35]);
                end
              $fflush(fd);
              conWRITEMEM(addrCOUT, 36'b0);
           end
      end
   endtask

   //
   // putchar()
   //

   task putchar;
      input [0:7] ch;
      begin
         outBuf = {outBuf, ch};
      end
   endtask

   //
   // puts()
   //

   task puts;
      input [`STRDEF] s;
      begin
         outBuf = 0;
         while (s != 0)
           begin
              s = ljstr(s);
              putchar(s[0:7]);
              s = s << 8;
           end
      end
   endtask

   //
   // charout()
   //

   task charout;
      reg [0:35] temp;
      begin
         conREADMEM(addrCIN, temp);
         if ((outBuf != 0) && !temp[27])
           begin
              outBuf = ljstr(outBuf);
              conWRITEMEM(addrCIN, {23'b0, 1'b1, outBuf[0:7]});
              if ((outBuf[0:7] >= 8'h20) && (outBuf[0:7] < 8'h7f))
                $display("[%11.3f] KS10: CTY Input: \"%s\"", $time/1.0e3,
                         outBuf[0:7]);
              else
                $display("[%11.3f] KS10: CTY Input: \"<%02x>\"", $time/1.0e3,
                         outBuf[0:7]);
              outBuf = outBuf << 8;
           end
      end
   endtask

   //
   // Expect()
   //

   task expects;
      input [`STRDEF] inString;
      input [`STRDEF] outString;
      inout state;
      begin
         if (inString == inBuf)
           begin
              if (state == 0)
                begin
                   $display("[%11.3f] KS10: Expect(%s) triggered.", $time/1.0e3, inString);

                   //
                   // Need to delay output otherwise the response will come
                   // before the KS10 software is ready.
                   //

                   #(`SIM_EXPECT_DELAY);
                   puts(outString);
                   state = 1;
                   //$display("[%11.3f] KS10: outBuf is \"%s\".", outBuf);
                end
           end
         else
           state = 0;
      end
   endtask

   //
   // Initialization.
   //
   // All Console IO must be here since the KS10 interface is single thread.
   //

   wire haltLED = !LED_HALT_N;
`ifdef SIM_CHTEST

   //
   // SIM_CHTEST: test the CH11 Chaosnet interface
   //
   // Details
   //  Before the diagnostic starts, this plays both sides of the CH11: the
   //  KS10 side with console IO reads and writes to the CH11 registers, and
   //  the console side with the CH11 console registers.  It sends a packet,
   //  receives one, and checks the CSR bits, the bit count, the interrupt
   //  request, the lost count, TCL and RST.  The console accesses take the
   //  semaphore, because the tape model polls the console too.
   //

   localparam [31:0] addrCHCCR = 32'h4000_003c,
                     addrCHTXD = 32'h4000_0040,
                     addrCHRXD = 32'h4000_0044,
                     addrCHCMD = 32'h4000_0048;

   localparam [14:35] chCSR = 22'o3764140,
                      chMYN = 22'o3764142,
                      chRBF = 22'o3764144,
                      chRBC = 22'o3764146,
                      chXMT = 22'o3764152;

   localparam [15:0] chNODEADDR = 16'o1234;

   integer chERRS;

   task chRD;
      input  [14:35] addr;
      output [15: 0] data;
      reg    [ 0:35] d;
      begin
         key.get(1);
         conREADIO(addr, d);
         key.put(1);
         data = d[20:35];
      end
   endtask

   task chWR;
      input [14:35] addr;
      input [15: 0] data;
      begin
         key.get(1);
         conWRITEIO(addr, {20'b0, data});
         key.put(1);
      end
   endtask

   task chCSLRD;
      input  [31:0] addr;
      output [31:0] data;
      reg    [0:31] d;
      begin
         key.get(1);
         conREAD32(addr, d);
         key.put(1);
         data = d;
      end
   endtask

   task chCSLWR;
      input [31:0] addr;
      input [31:0] data;
      begin
         key.get(1);
         conWRITE32(addr, data);
         key.put(1);
      end
   endtask

   task chCHECK;
      input [15:0] got;
      input [15:0] want;
      input [8*24:1] name;
      begin
         if (got !== want)
           begin
              $display("[%11.3f] CHTEST: FAIL %0s = %06o, expected %06o", $time/1.0e3, name, got, want);
              chERRS = chERRS + 1;
           end
      end
   endtask

   task chTEST;
      integer      i;
      reg   [15:0] d;
      reg   [31:0] r;
      reg   [15:0] pkt[0:7];
      begin
         chERRS = 0;
         pkt[0] = 16'o100001;
         pkt[1] = 16'o052525;
         pkt[2] = 16'o125252;
         pkt[3] = 16'o000777;
         pkt[4] = 16'o004321;           // Destination (last word written)
         pkt[5] = 16'o004321;           // RX trailer: destination
         pkt[6] = 16'o007654;           // RX trailer: source
         pkt[7] = 16'o012345;           // RX trailer: check

         //
         // Node address and reset state
         //

         chCSLWR(addrCHCCR, {15'b0, 1'b1, chNODEADDR});
         chRD(chMYN, d);  chCHECK(d, chNODEADDR, "MYN");
         chWR(chCSR, 16'o020000);                                 // RST
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after RST");
         chRD(chRBC, d);  chCHECK(d, 16'o007777, "RBC when empty");
         chRD(chRBF, d);  chCHECK(d, 16'o000000, "RBF when empty");

         //
         // Transmit five words
         //

         for (i = 0; i < 5; i = i + 1)
           chWR(chMYN, pkt[i]);
         chRD(chCSR, d);  chCHECK(d, 16'o000000, "CSR after WBF");
         chCSLRD(addrCHCCR, r);
         chCHECK({15'b0, r[17]}, 16'd0, "TX ready before XMT");
         chRD(chXMT, d);  chCHECK(d, chNODEADDR, "XMT");
         chRD(chCSR, d);  chCHECK(d, 16'o000001, "CSR after XMT (BSY)");
         chCSLRD(addrCHCCR, r);
         chCHECK({15'b0, r[17]}, 16'd1, "TX ready after XMT");
         chCHECK({7'b0, r[31:23]}, 16'd5, "TX length");
         chCHECK(r[15:0], chNODEADDR, "CCR node");
         for (i = 0; i < 5; i = i + 1)
           begin
              chCSLRD(addrCHTXD, r);
              chCHECK({15'b0, r[16]}, 16'd1, "TX word valid");
              chCHECK(r[15:0], pkt[i], "TX word");
           end
         chCSLWR(addrCHCMD, 32'h8000_0000);                       // TX done
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after TX done");

         //
         // TX interrupt: TDN & TEN
         //

         chWR(chCSR, 16'o000040);
         #1000;
         chCHECK({15'b0, uKS10.uCH11.chINT}, 16'd1, "TX interrupt");
         chWR(chCSR, 16'o000000);
         #1000;
         chCHECK({15'b0, uKS10.uCH11.chINT}, 16'd0, "No interrupt");

         //
         // Receive eight words (five + the three trailer words)
         //

         chCSLRD(addrCHCCR, r);
         chCHECK({15'b0, r[18]}, 16'd1, "RX free");
         for (i = 0; i < 8; i = i + 1)
           chCSLWR(addrCHRXD, {16'b0, pkt[i]});
         chCSLWR(addrCHCMD, 32'h4000_0000);                       // RX commit
         chCSLRD(addrCHCCR, r);
         chCHECK({15'b0, r[18]}, 16'd0, "RX not free");
         chRD(chCSR, d);  chCHECK(d, 16'o100200, "CSR after RX");
         chRD(chRBC, d);  chCHECK(d, 16'o000177, "RBC (8 words)");
         chWR(chCSR, 16'o000020);                                 // REN
         #1000;
         chCHECK({15'b0, uKS10.uCH11.chINT}, 16'd1, "RX interrupt");
         for (i = 0; i < 8; i = i + 1)
           begin
              chRD(chRBF, d);  chCHECK(d, pkt[i], "RBF");
           end
         chRD(chRBC, d);  chCHECK(d, 16'o007777, "RBC after reading");
         chRD(chRBF, d);  chCHECK(d, 16'o000000, "RBF past the end");
         chCSLWR(addrCHCMD, 32'h1000_0000);                       // Lost
         chCSLWR(addrCHCMD, 32'h1000_0000);                       // Lost
         chRD(chCSR, d);  chCHECK(d, 16'o102220, "CSR with LOST=2");
         chWR(chCSR, 16'o000010);                                 // RCL
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after RCL");
         #1000;
         chCHECK({15'b0, uKS10.uCH11.chINT}, 16'd0, "No interrupt after RCL");

         //
         // A bad check word sets ERR
         //

         chCSLWR(addrCHRXD, {16'b0, pkt[0]});
         chCSLWR(addrCHCMD, 32'h6000_0000);                       // RX commit, error
         chRD(chCSR, d);  chCHECK(d, 16'o140200, "CSR with ERR");
         chRD(chRBC, d);  chCHECK(d, 16'o000017, "RBC (1 word)");
         chWR(chCSR, 16'o000010);                                 // RCL
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after RCL (ERR)");

         //
         // TCL ends a transmission that the console did not finish
         //

         chWR(chMYN, pkt[0]);
         chRD(chXMT, d);
         chRD(chCSR, d);  chCHECK(d, 16'o000001, "CSR before TCL");
         chWR(chCSR, 16'o000400);                                 // TCL
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after TCL");
         chCSLRD(addrCHCCR, r);
         chCHECK({15'b0, r[17]}, 16'd0, "TX ready after TCL");

         //
         // RST clears everything
         //

         chWR(chCSR, 16'o000066);                                 // LUP, SPY, REN, TEN
         chCSLRD(addrCHCCR, r);
         chCHECK({14'b0, r[20:19]}, 16'd3, "CCR LUP and SPY");
         chWR(chCSR, 16'o020000);                                 // RST
         chRD(chCSR, d);  chCHECK(d, 16'o000200, "CSR after RST");

         $display("[%11.3f] CHTEST: CH11 test complete, %0d errors", $time/1.0e3, chERRS);
      end
   endtask

`endif

`ifdef SIM_UCTEST

   //
   // SIM_UCTEST: test the console microcode registers
   //
   // Details
   //  Before the diagnostic starts, this checks the power-up values of the
   //  microcode address registers, then writes the whole CROM through the
   //  console port, first with the complement of the microcode and then with
   //  the microcode, and reads it back each time.  The diagnostic then runs
   //  on microcode that was written through the console port, which also
   //  checks the bit order as the CPU sees it.  The console accesses take
   //  the semaphore, because the tape model polls the console too.
   //

   localparam [31:0] addrUCDATA0   = 32'h4000_00c0,
                     addrUCDATA1   = 32'h4000_00c4,
                     addrUCDATA2   = 32'h4000_00c8,
                     addrUCDATA3   = 32'h4000_00cc,
                     addrUCADDR    = 32'h4000_00d0,
                     addrUCFETCH   = 32'h4000_00d4,
                     addrUCSTRTIO  = 32'h4000_00d8,
                     addrUCPIOFF0  = 32'h4000_00dc,
                     addrUCPIOFF1  = 32'h4000_00e0;

   reg [0:107] ucFILE[0:4095];
   integer     ucERRS;

   task ucWRITE;
      input [0: 11] addr;
      input [0:107] word;
      begin
         key.get(1);
         conWRITE32(addrUCDATA0, word[76:107]);
         conWRITE32(addrUCDATA1, word[44: 75]);
         conWRITE32(addrUCDATA2, word[12: 43]);
         conWRITE32(addrUCDATA3, {20'b0, word[0:11]});
         conWRITE32(addrUCADDR,  {1'b1, 19'b0, addr});
         key.put(1);
      end
   endtask

   task ucREAD;
      input  [0: 11] addr;
      output [0:107] word;
      reg    [0: 31] d0, d1, d2, d3;
      begin
         key.get(1);
         conWRITE32(addrUCADDR, {20'b0, addr});
         conREAD32(addrUCDATA0, d0);
         conREAD32(addrUCDATA1, d1);
         conREAD32(addrUCDATA2, d2);
         conREAD32(addrUCDATA3, d3);
         key.put(1);
         word = {d3[20:31], d2, d1, d0};
      end
   endtask

   task ucCHECKREG;
      input [31:0] addr;
      input [0:11] expect12;
      input [8*12:1] name;
      reg   [0:31] d;
      begin
         key.get(1);
         conREAD32(addr, d);
         key.put(1);
         if (d !== {20'b0, expect12})
           begin
              $display("[%11.3f] UCTEST: FAIL %0s = %o, expected %o", $time/1.0e3, name, d, expect12);
              ucERRS = ucERRS + 1;
           end
      end
   endtask

   task ucTEST;
      integer     i, pass, errs;
      reg [0:107] word, want;
      begin
         ucERRS = 0;
         $readmemh(`CROM_DAT, ucFILE);
         ucCHECKREG(addrUCFETCH,  12'o0110, "NICOND-FETCH");
         ucCHECKREG(addrUCSTRTIO, 12'o3726, "STRTIO");
         ucCHECKREG(addrUCPIOFF0, 12'o3673, "PIOFF0");
         ucCHECKREG(addrUCPIOFF1, 12'o0335, "PIOFF1");
         $display("[%11.3f] UCTEST: Microcode address registers checked, %0d errors", $time/1.0e3, ucERRS);
         for (pass = 0; pass < 2; pass = pass + 1)
           begin
              for (i = 0; i < 4096; i = i + 1)
                ucWRITE(i, (pass == 0) ? ~ucFILE[i] : ucFILE[i]);
              errs = 0;
              for (i = 0; i < 4096; i = i + 1)
                begin
                   want = (pass == 0) ? ~ucFILE[i] : ucFILE[i];
                   ucREAD(i, word);
                   if (word !== want)
                     begin
                        if (errs < 10)
                          $display("[%11.3f] UCTEST: FAIL CROM[%o] = %h, expected %h", $time/1.0e3, i[11:0], word, want);
                        errs = errs + 1;
                     end
                end
              $display("[%11.3f] UCTEST: Pass %0d (%0s): 4096 words written and read back, %0d errors",
                       $time/1.0e3, pass + 1, (pass == 0) ? "complement" : "microcode", errs);
              ucERRS = ucERRS + errs;
           end
         if (ucERRS != 0)
           begin
              $display("[%11.3f] UCTEST: FAILED with %0d errors", $time/1.0e3, ucERRS);
              $finish;
           end
         $display("[%11.3f] UCTEST: Passed.  Starting the diagnostic on microcode written by the console.", $time/1.0e3);
      end
   endtask

`endif

   integer    fd_cty;
   reg [0:35] temp;
   reg [0:63] temp64;
   reg [0:63] state;

   initial
     begin

        //
        // Initialize semaphore
        //

        key = new(1);

        $display("[%11.3f] KS10: Starting %s Diagnostic Simulation.", $time/1.0e3, `DIAG);

        fd_cty = $fopen("cty_out.txt", "w");

        //
        //
        //

        inBuf  <= 0;
        outBuf <= 0;
        state  <= 0;

        //
        //  Write to Console Instruction Register
        //

        #1000
        conWRITE36(addrREGCIR, valREGCIR);

        //
        // Enable 8 channels of the DZ11
        //

        conWRITE32(addrREGDZCCR, 32'h0000ff00);

        //
        // Put the printer on-line.  Set the baud rate
        //

        conWRITE32(addrREGLPCCR, 32'h02590001);

        //
        // MT0 present, on-line, write-enabled
        //  SIM_DEFS="MT_CCR=0" makes all tape drives not present.
        //

`ifdef MT_CCR
        conWRITE32(addrREGMTCCR, `MT_CCR);
`else
        conWRITE32(addrREGMTCCR, 32'h00010100);
`endif

        //
        // Enable UNIT0, UNIT1, and UNIT2 disk drives
        //  SIM_DEFS="RP_MOL=n" selects other drives (bit 0 = unit 0),
        //  for example RP_MOL=199 for units 0, 1, 2, 6, and 7.
        //

`ifdef RP_MOL
        conWRITE32(addrREGRPCCR, {8'h00, 8'(`RP_MOL), 8'(`RP_MOL), 8'h00});
`else
        conWRITE32(addrREGRPCCR, 32'h00070700);
`endif

        //
        // Set jumper W3 and W6 of the DPCCR
        // Enable the H325 loopback connector
        //

        conWRITE32(addrREGDPCCR, 32'h00000d00);

        //
        // Initialize the Breakpoint Registers
        //

        conWRITE36(addrBRAR0, `valBRAR0);
        conWRITE36(addrBRMR0, `valBRMR0);
        conWRITE36(addrBRAR1, `valBRAR1);
        conWRITE36(addrBRMR1, `valBRMR1);
        conWRITE36(addrBRAR2, `valBRAR2);
        conWRITE36(addrBRMR2, `valBRMR2);
        conWRITE36(addrBRAR3, `valBRAR3);
        conWRITE36(addrBRMR3, `valBRMR3);

        //
        // Readback Some Console Register
        //

        conREAD36(addrREGCIR, temp);
        $display("[%11.3f] KS10: CIR  is \"%12o\"", $time/1.0e3, temp);

        conWRITEIO(22'o1776710, 36'o2); // Select Disk Unit 2

        conREADIO(22'o1776726, temp);
        $display("[%11.3f] KS10: RPDT[2] is \"%6o\"", $time/1.0e3, temp);

        conREADIO(22'o1776730, temp);
        $display("[%11.3f] KS10: RPSN[2] is \"%6o\"", $time/1.0e3, temp);

        conREADIO(22'o1776712, temp);
        $display("[%11.3f] KS10: RPDS[2] is \"%6o\"", $time/1.0e3, temp);

        conWRITEIO(22'o3772450, 36'o0); // Select Tape Unit 0

        conREADIO(22'o3772466, temp);
        $display("[%11.3f] KS10: MTDT[0] is \"%6o\"", $time/1.0e3, temp);

        conREADIO(22'o3772470, temp);
        $display("[%11.3f] KS10: MTSN[0] is \"%6o\"", $time/1.0e3, temp);

        conREADIO(22'o3772452, temp);
        $display("[%11.3f] KS10: MTDS[0] is \"%6o\"", $time/1.0e3, temp);

        conREAD64(addrVERSION, temp64);
        $display("[%11.3f] KS10: FVR  is \"%c%c%c%c %c%c%c%c\".", $time/1.0e3,
                 temp64[56:63], temp64[48:55], temp64[40:47], temp64[32:39],
                 temp64[24:31], temp64[16:23], temp64[ 8:15], temp64[ 0: 7]);

`ifdef SIM_CHTEST
        //
        // The microcode has halted by the time the CH11 test is done, so reset
        // the KS10 again: the start below then catches the startup halt.
        //

        chTEST;
        key.get(1);
        conWRITE32(addrREGSTATUS, statRESET);
        key.put(1);
`endif

`ifdef SIM_UCTEST
        //
        // Test the console microcode registers with the KS10 reset, as the
        // console does when it loads microcode.  The IO set-up above has let
        // the KS10 out of reset, so reset it again.  This comes after the IO
        // set-up because the testbench's RH11 accesses go unacknowledged if
        // they come this long after power-up.
        //

        key.get(1);
        conWRITE32(addrREGSTATUS, statRESET);
        key.put(1);
        ucTEST;
`endif

`ifdef SIM_UCITS
        //
        // SIM_UCITS: run the ITS microcode.  Build with CROM_DAT set to the
        // ITS microcode and set the microcode addresses that the CPU
        // hardware uses, as the console uc --load command does.  The IO
        // set-up above has let the KS10 out of reset and the microcode has
        // already halted, so reset it again: the start below then catches
        // the startup halt.
        //

        key.get(1);
        conWRITE32(addrREGSTATUS, statRESET);
        conWRITE32(32'h4000_00d4, 32'o0070);    // NICOND-FETCH
        conWRITE32(32'h4000_00d8, 32'o3553);    // STRTIO
        conWRITE32(32'h4000_00dc, 32'o3517);    // J after the PI10 LOAD PI
        conWRITE32(32'h4000_00e0, 32'o0255);    // J after the XJEN LOAD PI
        key.put(1);
        $display("[%11.3f] KS10: ITS microcode addresses set", $time/1.0e3);
`endif

        //
        // Write to Control/Status Register
        // Release RESET and set RUN.
        //

        conWRITE32(addrREGSTATUS, statRUN | statKSSPEED | statMEM512K);
        $display("[%11.3f] KS10: Starting KS10", $time/1.0e3);

        //
        // Handle Startup.
        //
        // Details
        //  The Microcode will always halt at startup.  Catch the halt at
        //  startup (only).  When this occurs momentarily push the RUN, EXEC,
        //  and CONT button to continue execution.
        //

        @(posedge haltLED)
          begin

             $display("[%11.3f] KS10: CPU Halted", $time/1.0e3);
             printHaltStatus;

             //
             // Initialize Console Communcations Area
             //

             conWRITEMEM(addrSWITCH,  36'o000000_000000);       // Initialize Switch Register
             conWRITEMEM(addrKASW,    36'o003740_000000);       // Keep Alive Status Word
             conWRITEMEM(addrCIN,     36'o000000_000000);       // Console Input
             conWRITEMEM(addrCOUT,    36'o000000_000000);       // Console Output
             conWRITEMEM(addrKIN,     36'o000000_000000);       // Klinik Input
             conWRITEMEM(addrKOUT,    36'o000000_000000);       // Klinik Output
`ifdef RPBOOT
             conWRITEMEM(addrRHBASE,  36'o000001_776700);       // RP Base Address
             conWRITEMEM(addrRHUNIT,  `RPBOOT_UNIT);           // Boot Disk Unit Number
             conWRITEMEM(addrMTPARAM, 36'o000000_000000);       // MT Parameters
`else
             conWRITEMEM(addrRHBASE,  36'o000003_772440);       // MT Base Address
             conWRITEMEM(addrRHUNIT,  36'o000000_000000);       // Boot Tape Unit Number
             conWRITEMEM(addrMTPARAM, 36'o000000_002000);       // MT Parameters (1600 BPI, COREDUMP, SLAVE 0
`endif

             //
             // Start executing code (Push the Continue Button).
             //

`ifdef ENABLE_TIMER
             conWRITE32(addrREGSTATUS, (statEXEC | statCONT | statRUN | statTRAPEN | statTIMEREN | statKSSPEED | statMEM512K));
`else
             conWRITE32(addrREGSTATUS, (statEXEC | statCONT | statRUN | statTRAPEN | statKSSPEED | statMEM512K));
`endif
          end

       @(negedge haltLED)

`ifdef SIM_CSLDMA

        //
        // Do what the console 'rp boot' does: read one disk block by DMA
        // while polling RHCS1 from the console, then report UBA1 status.
        // Repeated with the console polling as fast as it can, to catch a
        // console IO cycle that collides with a UBA DMA cycle.
        //

        begin : csldma
           integer blk, polls;
           for (blk = 0; blk < 3; blk = blk + 1)
             begin
                conWRITEIO(22'o1776710, 36'o000040);            // RHCS2 = CLR
                conWRITEIO(22'o1776710, 36'o000000);            // Unit 0
                conWRITEIO(22'o1763001, 36'o140001);            // UBA page 1 -> 1000, FTM, VLD
                conWRITEIO(22'o1776716, 36'o000377);            // Clear attentions
                conWRITEIO(22'o1776700, 36'o000021);            // Read-in preset
                conWRITEIO(22'o1776702, 36'o176000);            // WC = -1024
                conWRITEIO(22'o1776704, 36'o004000);            // BA = 4000
                conWRITEIO(22'o1776706, blk + 1);               // DA
                conWRITEIO(22'o1776734, 36'o000000);            // DC
                conWRITEIO(22'o1776700, 36'o000071);            // Read data
                polls = 0;
                temp  = 0;
                while (!temp[28])
                  begin
                     conREADIO(22'o1776700, temp);
                     polls = polls + 1;
                  end
                $display("[%11.3f] CSLDMA: block %0d done after %0d CS1 polls, CS1=%06o", $time/1.0e3, blk + 1, polls, temp[18:35]);
                conREADIO(22'o1763100, temp);
                $display("[%11.3f] CSLDMA: UBA1 SR = %06o%s", $time/1.0e3, temp[18:35], temp[18] ? "  <<< TMO SET" : "");
                conREADIO(22'o1776710, temp);
                $display("[%11.3f] CSLDMA: RHCS2 = %06o", $time/1.0e3, temp[18:35]);
             end
           conREADMEM(18'o001000, temp);
           $display("[%11.3f] CSLDMA: mem[1000] = %012o", $time/1.0e3, temp);
           $stop;
        end

`endif

        //
        // Console Processing and Monitoring
        //

        forever

          @(posedge cpuCLK)

          begin

             //
             // Stop simulation if the KS10 halts
             //

             if (haltLED)
               begin
                  $display("[%11.3f] KS10: CPU Halted...", $time/1.0e3);
                  printHaltStatus;
                  $stop;
               end

             //
             // Handle CTY IO
             //

             key.get(1);
             getchar(fd_cty);

             //
             // Diagnostics without their own script use test_default.vh,
             // which answers the TTY SWITCH CONTROL dialog.
             //

             `ifdef DIAG_DSKCG
                `include "test_dskcg.vh"
             `elsif DIAG_DSKEC
                `include "test_dskec.vh"
             `elsif DIAG_DSKDA
                `include "test_dskda.vh"
             `elsif DIAG_DSDZA
                `include "test_dsdza.vh"
             `elsif DIAG_DSRPA
                `include "test_dsrpa.vh"
             `elsif DIAG_DSRMB
                `include "test_dsrmb.vh"
             `elsif DIAG_DSLPA
                 `include "test_dslpa.vh"
             `elsif DIAG_DSDUA
                 `include "test_dsdua.vh"
             `elsif DIAG_DSKMA
                 `include "test_dskma.vh"
             `elsif DIAG_DSTUA
                 `include "test_dstua.vh"
             `elsif DIAG_DSTUB
                 `include "test_dstub.vh"
             `elsif DIAG_T10BOOT
                 `include "test_t10boot.vh"
             `elsif DIAG_DSUBA
                 `include "test_dsuba.vh"
             `else
                 `include "test_default.vh"
             `endif

             charout();
             key.put(1);

          end
     end

   //
   // Thread to interact with the tape simulator
   //

`define SIMMT
`ifdef SIMMT

`include "mtsim.sv"

   initial
     begin
        mtSIM_INIT();
        forever
          begin
             #100
             key.get(1);
             mtSIM_RUN(addrMTDIR);
             key.put(1);
          end
     end
`endif

   //
   // Periodically flush the output buffer
   //

   always
     begin
        #1000000 $fflush(fd_cty);
     end

   //
   // KS10
   //

   KS10 uKS10 (
      .rst              (rst),
      .clk              (clk),
      // Front Panel
      .SW_RESET_N       (SW_RESET_N),
      .SW_BOOT_N        (SW_BOOT_N),
      .SW_HALT_N        (SW_HALT_N),
      .LED_PWR_N        (LED_PWR_N),
      .LED_RESET_N      (LED_RESET_N),
      .LED_HALT_N       (LED_HALT_N),
      .LED_BOOT_N       (LED_BOOT_N),
      .SPARE0           (SPARE0),
      .SPARE1           (SPARE1),
      .SPARE2           (SPARE2),
      // External SD Card
      .ESD_SCLK         (ESD_SCLK),
      .ESD_DI           (ESD_DI),
      .ESD_DO           (ESD_DO),
      .ESD_DIO          (ESD_DIO),
      .ESD_RST_N        (ESD_RST_N),
      .ESD_RD_N         (ESD_RD_N),
      .ESD_WR_N         (ESD_WR_N),
      .ESD_CS_N         (ESD_CS_N),
      .ESD_ADDR         (ESD_ADDR),
      // DZ11 Interfaces
      .DZ_RXD           (DZ_RXD),
      .DZ_TXD           (DZ_TXD),
      .DZ_DTR           (DZ_DTR),
      // LP26 Interface
      .LP_TXD           (LP_TXD),
      .LP_RXD           (LP_RXD),
      // SD Interfaces
      .SD_MISO          (SD_MISO),
      .SD_MOSI          (SD_MOSI),
      .SD_SCLK          (SD_SCLK),
      .SD_SS_N          (SD_SS_N),
      .SD_CD            (8'hff),
      .SD_WP            (8'h00),
      // SSRAM Interfaces
      .SSRAM_CLK        (SSRAM_CLK),
      .SSRAM_WE_N       (SSRAM_WE_N),
      .SSRAM_A          (SSRAM_A),
      .SSRAM_D          (SSRAM_D),
      .SSRAM_ADV        (SSRAM_ADV),
      // LEDS
      .RP_LEDS          (RP_LEDS),
      // DE10-Nano Interfaces
      .KEY              (KEY),
      .SW               (SW),
      // AXI Interface
      .axiAWADDR        (axiAWADDR),
      .axiAWVALID       (axiAWVALID),
      .axiAWPROT        (axiAWPROT),
      .axiAWREADY       (axiAWREADY),
      .axiWDATA         (axiWDATA),
      .axiWSTRB         (axiWSTRB),
      .axiWVALID        (axiWVALID),
      .axiWREADY        (axiWREADY),
      .axiARADDR        (axiARADDR),
      .axiARVALID       (axiARVALID),
      .axiARPROT        (axiARPROT),
      .axiARREADY       (axiARREADY),
      .axiRDATA         (axiRDATA),
      .axiRRESP         (axiRRESP),
      .axiRVALID        (axiRVALID),
      .axiRREADY        (axiRREADY),
      .axiBRESP         (axiBRESP),
      .axiBVALID        (axiBVALID),
      .axiBREADY        (axiBREADY),
      // CPU clock out
      .cpuCLK           (cpuCLK),
      .cpuRST           (cpuRST),
      .mtDIRO           (mtDIRO)
   );

   //
   // SSRAM
   //

`ifdef SSRAMx36

   CY7C1460 SSRAM (
      .clk              (SSRAM_CLK),
      .cenb             (1'b0),
      .adv_lb           (SSRAM_ADV),
      .bws              (4'b00),
      .oeb              (1'b0),
      .we_b             (SSRAM_WE_N),
      .ce1b             (1'b0),
      .ce2              (1'b1),
      .ce3b             (1'b0),
      .mode             (1'b0),
      .a                (SSRAM_A[19:0]),
      .d                (SSRAM_D[35:0])
   );

`endif

`ifdef SSRAMx18

   CY7C1463 SSRAM (
      .clk              (SSRAM_CLK),
      .cenb             (1'b0),
      .adv_lb           (SSRAM_ADV),
      .bws              (2'b00),
      .oeb              (1'b0),
      .we_b             (SSRAM_WE_N),
      .ce1b             (1'b0),
      .ce2              (1'b1),
      .ce3b             (1'b0),
      .mode             (1'b0),
      .a                (SSRAM_A[20:0]),
      .d                (SSRAM_D)
   );

`endif

   //
   // SD Card Simulation
   //
   // SDSIM synchronizes SD_SCLK before using it. It must be clocked faster
   // than cpuCLK or it falls an SCLK edge behind when the SD controller
   // switches the SPI interface to the fast clock rate.
   //

   SDSIM SD (
      .clk          (clk),
      .rst          (cpuRST),
      .SD_MISO      (SD_MISO),
      .SD_MOSI      (SD_MOSI),
      .SD_SCLK      (SD_SCLK),
      .SD_SS_N      (SD_SS_N)
   );

`ifdef SIM_LPR

   //
   // LPR Debug Simulation
   //

   wire       intr;
   wire       clken;
   wire [7:0] data;
   integer    fd_lpt;

   //
   // Open printer output fd_lpt
   //

   initial
     begin
        fd_lpt = $fopen("lpr_out.txt", "w");
     end

   //
   // Printer baud rate generator
   //

   UART_BRG lprBRG (
      .clk          (cpuCLK),
      .rst          (cpuRST),
      .speed        (`UARTBR_115200),
      .clken        (clken)
   );

   //
   // Printer serial data receiver
   //

   UART_RX lprRX (
      .clk          (cpuCLK),
      .rst          (cpuRST),
      .clr          (1'b0),
      .clken        (clken),
      .length       (`UARTLEN_8),
      .parity       (`UARTPAR_NONE),
      .stop         (`UARTSTOP_1),
      .rxd          (LP_TXD),
      .rfull        (1'b0),
      .full         (),
      .intr         (intr),
      .data         (data),
      .pare         (),
      .frme         (),
      .ovre         ()
   );

   //
   // Print characters
   //

   always @(posedge cpuCLK)
     begin
        if (intr)
          begin
             $fwrite(fd_lpt, "%c", {1'b0, data[6:0]});
             $fflush(fd_lpt);
          end
     end

`endif

endmodule
