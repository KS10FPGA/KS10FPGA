////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   KS10 CPU
//
// Details
//
// File
//   cpu.sv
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
`include "apr.vh"
`include "bus.vh"

module CPU (
      input  wire          rst,         // Reset
      input  wire          clk,         // Clock
      input  wire  [ 1: 4] clkT,        // Clock
      ks10bus.device       cpuBUS,      // KS10 backplane bus
      // Breakpoint
      input  wire          brHALT,      // Breakpoint
      // Console
      input  wire          cslRUN,      // Run
      input  wire          cslHALT,     // Halt
      input  wire          cslCONT,     // Continue
      input  wire          cslEXEC,     // Execute
      input  wire          cslTIMEREN,  // Timer Enable
      input  wire          cslTRAPEN,   // Enable Traps
      input  wire          cslCACHEEN,  // Enable Cache
      input  wire          cslKSSPEED,  // Run at KS10 speed
      input  wire          cslINTRI,    // Console Interrupt to CPU
      // Microcode
      input  wire          cslUCWR,     // Console CROM write
      input  wire  [ 0: 11] cslUCADDR,  // Console CROM address
      input  wire  [ 0:107] cslUCDATA,  // Console CROM write data
      output logic [ 0:107] cpuUCDATA,  // Console CROM read data
      input  wire  [ 0: 11] cslUCFETCH, // Microcode address of NICOND-FETCH
      input  wire  [ 0: 11] cslUCSTRTIO,// Microcode address of STRTIO
      input  wire  [ 0: 11] cslUCPIOFF0,// Microcode address after the PI10 LOAD PI
      input  wire  [ 0: 11] cslUCPIOFF1,// Microcode address after the XJEN LOAD PI
      output logic         cslINTRO,    // CPU Interrupt to Console
      output logic [ 0:35] cpuADDRO,    // CPU Addr and Flags
      output logic         cpuHALT,     // CPU Halt Status
      output logic         cpuRUN,      // CPU Run Status
      output logic         cpuEXEC,     // CPU Exec Status
      output logic         cpuCONT,     // CPU Cont Status
      // Trace
      output logic [18:35] cpuPC,       // Program Counter Register
      output logic [ 0:35] cpuHR,       // Instruction Register
      output logic         regsLOAD,    // Register update
      output logic         vmaLOAD      // VMA update
   );

   //
   // ROMS
   //

   logic [0:107] crom;          // Control ROM
   logic [0: 35] drom;          // Dispatch ROM

   //
   // Flags
   //

   logic nxmINTR;               // Non-existent memory interrupt
   logic nxmERR;                // Non-existent memory page fail
   logic memWAIT;               // Wait for memory
   logic ioWAIT;                // Wait for memory
   logic ioBUSY;                // IO is busy
   logic opJRST0;               // JRST 0 Instruction
   logic skipJFCL;              // JFCL Instruction
   logic trapCYCLE;             // Trap Cycle

   //
   // Prioity Interrupts
   //

   logic piINTR;                // Priority Interrupt
   logic piDBGHALT;             // Debug: PI hardware left off (pi.v)
   logic [ 0: 2] piCURPRI;      // Current Interrupt Priority
   logic [ 0: 2] piREQPRI;      // Requested Interrupt Priority

   //
   // PXCT
   //

   logic         prevEN;        // Conditionally use Previous Context
   logic [ 0: 5] acBLOCK;       // AC Block

   //
   // ALU Flags
   //

   logic [ 0: 8] aluFLAGS;      // ALU Flags

   //
   // PC Flags
   //

   logic [ 0:17] pcFLAGS;       // PC Flags

   //
   // APR Flags
   //

   logic [22:35] aprFLAGS;      // APR Flags
   logic [ 1: 7] aprINTR;       // APR Interrupt Request

   //
   // VMA Register
   //

   logic [ 0:35] vmaREG;        // VMA Register

   //
   // Paging
   //

   logic         pageFAIL;      // Page Fail
   logic [16:26] pageADDR;      // Page Address
   logic [ 0: 3] pageFLAGS;     // Page Flags

   //
   // Timer
   //

   logic         timerINTR;     // Timer Interrupt
   logic [18:35] timerCOUNT;    // Millisecond timer

   //
   // Instruction Register IR
   //

   logic [ 0:17] regIR;         // Instruction Register (IR)
   logic         xrPREV;        // XR is previous

   //
   // Internal Buses
   //

   logic [ 0:35] dp;            // ALU output bus
   logic [ 0:35] dbus;          // DBUS Mux output
   logic [ 0:35] dbm;           // DBM Mux output
   logic [ 0:35] ramfile;       // RAMFILE output

   //
   // SCAD, SC, and FE
   //

   logic [ 0: 9] scad;          // Step count adder
   logic         scSIGN;        // Step Count Sign
   logic         feSIGN;        // Floating-point exponent Sign

   //
   // Dispatches
   //

   logic [ 8:11] dispNI;        // Next Instruction Dispatch
   logic [ 8:11] dispPF;        // Page Fail Dispatch
   logic [ 8:11] dispBYTE;      // Byte Dispatch
   logic [ 8:11] dispSCAD;      // SCAD Dispatch
   wire  [ 0:11] dispDIAG = 0;  // Diagnostic Dispatch

   //
   // Timing
   //

   logic         clkenDP;       // Clock Enable for Datapaths
   logic         clkenCR;       // Clock Enable for Control ROM
   logic         ksWAIT;        // KS10 speed stretch in progress

   //
   // Optional DPBUS Latch
   //

   reg [0:35] dpreg;

`define LATCH_DPBUS
`ifdef LATCH_DPBUS

   always_latch
     if (clkT[1])
       begin
          dpreg <= dp;
       end

`else

   always_comb
     begin
        dpreg <= dp;
     end

`endif

   //
   // Timing and Wait States
   //

   TIMING uTIMING (
      .clk              (clkT[1]),
      .rst              (rst),
      .crom             (crom),
      .drom             (drom),
      .feSIGN           (feSIGN),
      .busWAIT          (memWAIT | ioWAIT),
      .ksSPEED          (cslKSSPEED),
      .ksINH            (`busIO(cpuBUS.busADDRO)),
      .ksREAD           (cpuBUS.busREQO & !`busIO(cpuBUS.busADDRO) & `busREAD(cpuBUS.busADDRO)),
      .clkenDP          (clkenDP),
      .clkenCR          (clkenCR),
      .ksWAIT           (ksWAIT)
   );

   //
   // Execute clock enable
   //
   // Details
   //  When a microinstruction page fails, the microsequencer jumps to the
   //  page fail handler and saves the address of that microinstruction,
   //  which is re-executed when the handler returns.  The microinstruction
   //  that page fails must not change anything, because the page fail
   //  handler and the instruction cleanup code assume that it has not run.
   //  For example, POPJ does "MEM READ, [PC]_MEM": if it were allowed to
   //  load the PC, the page fail handler would back up the popped PC
   //  instead of the PC of the POPJ.
   //
   //  clkenEX is used by the logic that is changed by microinstructions.
   //  The timer, the console interface, the VMA (which already checks
   //  pageFAIL) and the page fail dispatch itself use clkenDP.
   //

   logic clkenEX;
   assign clkenEX = clkenDP & !pageFAIL;

   //
   // Arithmetic Logic Unit
   //

   ALU uALU (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .aluIN            (dbus),
      .aluFLAGS         (aluFLAGS),
      .aluOUT           (dp),
      .aluPC            (cpuPC),
      .aluHR            (cpuHR)
   );

   //
   // APR
   //

   APR uAPR (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .dp               (dp),
      .nxmINTR          (nxmINTR),
      .cslINTR          (cslINTRI),
      .aprFLAGS         (aprFLAGS),
      .aprINTR          (aprINTR)
   );

   //
   // Byte Dispatch
   //

   DISP_BYTE uDISP_BYTE (
      .dp               (dp),
      .dispBYTE         (dispBYTE)
   );

   //
   // Next Instruction Dispatch
   //

   DISP_NI uDISP_NI (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .aprFLAGS         (aprFLAGS),
      .pcFLAGS          (pcFLAGS),
      .cslTRAPEN        (cslTRAPEN),
      .cpuRUN           (cpuRUN),
      .dispNI           (dispNI),
      .trapCYCLE        (trapCYCLE)
   );

   //
   // Page Fail Dispatch
   //

   DISP_PF uDISP_PF (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenDP),
      .crom             (crom),
      .ucFETCH          (cslUCFETCH),
      .drom             (drom),
      .dp               (dp),
      .vmaREG           (vmaREG),
      .aprFLAGS         (aprFLAGS),
      .pageFLAGS        (pageFLAGS),
      .piINTR           (piINTR),
      .nxmERR           (nxmERR),
      .timerINTR        (timerINTR),
      .pageFAIL         (pageFAIL),
      .dispPF           (dispPF)
   );

   //
   // Memory/IO Bus
   //

   BUS uBUS (
      .clk              (clkT[1]),
      .rst              (rst),
      .dp               (dp),
      .crom             (crom),
      .ucSTRTIO         (cslUCSTRTIO),
      .vmaREG           (vmaREG),
      .pageFLAGS        (pageFLAGS),
      .pageADDR         (pageADDR),
      .aprFLAGS         (aprFLAGS),
      .piCURPRI         (piCURPRI),
      .cpuDATAO         (cpuBUS.busDATAO),
      .cpuADDRO         (cpuBUS.busADDRO),
      .cpuREQO          (cpuBUS.busREQO)
   );

   //
   // IO read data latch
   //
   //  The CPU reads IO data straight off the bus in the MEM READ
   //  microinstruction, which can be some clocks after the acknowledge.
   //  UBA DMA has priority over the CPU, and if it takes the bus in that
   //  window the arbiter no longer routes the UBA's acknowledge and data to
   //  the CPU, and the CPU reads zero.  On a vector cycle that is an
   //  Illegal Interrupt Instruction halt (T0 = 0), with the device believing
   //  its vector was delivered.
   //
   //  Keep the data from the acknowledge until the CPU's request goes away
   //  or changes.  The latch is cleared on a new request, so an
   //  unacknowledged cycle (e.g. a WRU with nobody interrupting) still reads
   //  zero.  Memory cycles use the bus data directly as before.
   //

   logic [0:35] ioDATA;
   logic [0:35] lastIOADDR;
   logic        lastIOREQ;

   always_ff @(posedge clkT[1])
     if (rst)
       begin
          ioDATA     <= 0;
          lastIOADDR <= 0;
          lastIOREQ  <= 0;
       end
     else
       begin
          lastIOADDR <= cpuBUS.busADDRO;
          lastIOREQ  <= cpuBUS.busREQO;
          if (cpuBUS.busACKI)
            ioDATA <= cpuBUS.busDATAI;
          else if (!(lastIOREQ & cpuBUS.busREQO & (lastIOADDR == cpuBUS.busADDRO)))
            ioDATA <= 0;
       end

   wire [0:35] cpuDATAI = (`busIO(cpuBUS.busADDRO) & !cpuBUS.busACKI) ? ioDATA : cpuBUS.busDATAI;

   //
   // Data Bus
   //

   DBM uDBM (
      .rst              (rst),
      .clk              (clkT[4]),
      .crom             (crom),
      .dp               (dp),
      .scad             (scad),
      .dispPF           (dispPF),
      .aprFLAGS         (aprFLAGS),
      .timerCOUNT       (timerCOUNT),
      .vmaREG           (vmaREG),
      .cpuDATAI         (cpuDATAI),
      .dbm              (dbm)
   );

   //
   // DBUS MUX
   //

   DBUS uDBUS (
      .crom             (crom),
      .piREQPRI         (piREQPRI),
      .vmaREG           (vmaREG),
      .pcFLAGS          (pcFLAGS),
      .dp               (dpreg),
      .ramfile          (ramfile),
      .dbm              (dbm),
      .dbus             (dbus)
   );

   //
   // Dispatch ROM
   //

   DROM uDROM (
      .clk              (clkT[1]),
      .clken            (clkenEX),
      .dbus             (dbus),
      .crom             (crom),
      .drom             (drom)
   );

   //
   // INTF
   //  Console Interface
   //

   INTF uINTF (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenDP),
      .crom             (crom),
      .brHALT           (brHALT | piDBGHALT),
      .cslRUN           (cslRUN),
      .cslHALT          (cslHALT),
      .cslCONT          (cslCONT),
      .cslEXEC          (cslEXEC),
      .cpuRUN           (cpuRUN),
      .cpuCONT          (cpuCONT),
      .cpuEXEC          (cpuEXEC),
      .cpuHALT          (cpuHALT)
   );

   //
   // Priority Interrupt Controller
   //

   PI uPI (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .ucFETCH          (cslUCFETCH),
      .ucPIOFF0         (cslUCPIOFF0),
      .ucPIOFF1         (cslUCPIOFF1),
      .dp               (dp),
      .aprINTR          (aprINTR),
      .ubaINTR          (cpuBUS.busINTRI),
      .piREQPRI         (piREQPRI),
      .piCURPRI         (piCURPRI),
      .piINTR           (piINTR),
      .piDBGHALT        (piDBGHALT)
   );

   //
   // Instruction Register
   //

   REGIR uIR (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .dbus             (dbus),
      .prevEN           (prevEN),
      .regIR            (regIR),
      .xrPREV           (xrPREV),
      .opJRST0          (opJRST0),
      .regsLOAD         (regsLOAD)
   );

   //
   // Microsequencer
   //

   USEQ uUSEQ (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenCR),
      .dp               (dp),
      .pageFAIL         (pageFAIL),
      .piINTR           (piINTR),
      .cpuEXEC          (cpuEXEC),
      .cpuCONT          (cpuCONT),
      .ioBUSY           (ioBUSY),
      .timerINTR        (timerINTR),
      .trapCYCLE        (trapCYCLE),
      .scSIGN           (scSIGN),
      .aluFLAGS         (aluFLAGS),
      .opJRST0          (opJRST0),
      .skipJFCL         (skipJFCL),
      .dispDIAG         (dispDIAG),
      .dispPF           (dispPF),
      .dispNI           (dispNI),
      .dispBYTE         (dispBYTE),
      .dispSCAD         (dispSCAD),
      .regIR            (regIR),
      .pcFLAGS          (pcFLAGS),
      .drom             (drom),
      .crom             (crom),
      .ucWR             (cslUCWR),
      .ucADDR           (cslUCADDR),
      .ucDATAI          (cslUCDATA),
      .ucDATAO          (cpuUCDATA)
   );

   //
   // Non-existant Device
   //

   NXD uNXD (
      .clk              (clkT[1]),
      .rst              (rst),
      .crom             (crom),
      .ucSTRTIO         (cslUCSTRTIO),
      .cpuADDRO         (cpuBUS.busADDRO),
      .cpuREQO          (cpuBUS.busREQO),
      .cpuACKI          (cpuBUS.busACKI),
      .cpuGNT           (cpuBUS.busREQI),
      .ioWAIT           (ioWAIT),
      .ioBUSY           (ioBUSY)
   );

   //
   // Non-existant Memory
   //

   NXM uNXM (
      .clk              (clkT[1]),
      .rst              (rst),
      .cpuADDRO         (cpuBUS.busADDRO),
      .cpuREQO          (cpuBUS.busREQO),
      .cpuGNT           (cpuBUS.busREQI),
      .cpuACKI          (cpuBUS.busACKI),
      .memWAIT          (memWAIT),
      .nxmINTR          (nxmINTR),
      .nxmERR           (nxmERR)
   );

   //
   // Pager
   //

   PAGER uPAGER (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .drom             (drom),
      .dp               (dp),
      .vmaREG           (vmaREG),
      .pageFLAGS        (pageFLAGS),
      .pageADDR         (pageADDR)
   );

   //
   // PC Flags
   //

   PCFLAGS uPCFLAGS (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .dp               (dp),
      .scad             (scad),
      .regIR            (regIR),
      .aluFLAGS         (aluFLAGS),
      .pcFLAGS          (pcFLAGS),
      .skipJFCL         (skipJFCL)
   );

   //
   // PXCT
   //  Previous context

   PXCT uPXCT (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .dp               (dp),
      .prevEN           (prevEN),
      .acBLOCK          (acBLOCK)
   );

   //
   // RAMFILE
   //

   RAMFILE uRAMFILE (
      .clk              (clkT[2]),
      .rst              (rst),
      .clken            (!pageFAIL & !ksWAIT),
      .crom             (crom),
      .dbus             (dbus),
      .regIR            (regIR),
      .xrPREV           (xrPREV),
      .vmaREG           (vmaREG),
      .acBLOCK          (acBLOCK),
      .ramfile          (ramfile)
   );

   //
   // SCAD
   //

   SCAD uSCAD (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenEX),
      .crom             (crom),
      .dp               (dp),
      .scSIGN           (scSIGN),
      .feSIGN           (feSIGN),
      .scad             (scad),
      .dispSCAD         (dispSCAD)
   );

   //
   // One millisecond (more or less) interval timer.
   //

   TIMER uTIMER (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenDP),
      .crom             (crom),
      .timerEN          (cslTIMEREN),
      .timerINTR        (timerINTR),
      .timerCOUNT       (timerCOUNT)
   );

   //
   // VMA
   //

   VMA uVMA (
      .clk              (clkT[1]),
      .rst              (rst),
      .clken            (clkenDP),
      .crom             (crom),
      .drom             (drom),
      .dp               (dp),
      .cpuEXEC          (cpuEXEC),
      .prevEN           (prevEN),
      .pcFLAGS          (pcFLAGS),
      .pageFAIL         (pageFAIL),
      .vmaREG           (vmaREG),
      .vmaLOAD          (vmaLOAD)
   );

   //
   //  KS10 Interrupt to Console
   //

   assign cslINTRO = `flagCSL(aprFLAGS);

   //
   // KS10 backplane bus connections
   //

   assign cpuBUS.busACKO  = 0;
   assign cpuBUS.busINTRO = 0;
   assign cpuADDRO = cpuBUS.busADDRO;   // For breakpoints

endmodule
