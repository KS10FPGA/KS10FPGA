////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   DUP11 Bit Synchronous Interface
//
// Details
//   The information used to design the DUP was obtained from the following
//   DEC docmument:
//
//   "DUP11 Bit Synchronous Interface Mantenance Manual", EK-DUP11_MM-003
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
//   dup11.sv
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

`include "dup11.vh"
`include "duprxcsr.vh"
`include "duprxdbuf.vh"
`include "duptxcsr.vh"
`include "duptxdbuf.vh"
`include "dupparcsr.vh"
`include "../uba/ubabus.vh"

module DUP11 (
      unibus.device       unibus,                       // Unibus connection
      input  wire         dupW3,                        // Configuration Wire 3
      input  wire         dupW5,                        // Configuration Wire 5
      input  wire         dupW6,                        // Configuration Wire 6
      input  wire         dupRI,                        // Ring Indication
      input  wire         dupCTS,                       // Clear To Send
      input  wire         dupDCD,                       // Data Carrier Detect
      input  wire         dupDSR,                       // Data Set Ready
      output wire         dupRTS,                       // Request to Send
      output wire         dupDTR,                       // Data Terminal Ready
      output wire         dupCLK,                       // Test Clock
      input  wire         dupRXC,                       // Receiver Clock
      input  wire         dupRXD,                       // Receiver Data
      input  wire         dupTXC,                       // Transmitter Clock
      output wire         dupTXD,                       // Transmitter Data
      output wire         dupTXLOAD,                    // Transmitter byte load (line bridge)
      output wire         dupTXABORT,                   // Transmitter abort (line bridge)
      output wire [ 7: 0] dupTXBYTE                     // Transmitter byte (line bridge)
   );

   //
   // Bus Interface
   //

   logic  clk;                                          // Clock
   logic  rst;                                          // Reset
   assign clk = unibus.clk;                             // Clock
   assign rst = unibus.rst;                             // Reset

   //
   // DUP Parameters
   //

   parameter [14:17] dupDEV  = `dup1DEV;                // DUP11 Device Number
   parameter [18:35] dupADDR = `dup1ADDR;               // DUP11 Base Address
   parameter [18:35] dupVECT = `dup1VECT;               // DUP11 Interrupt Vector
   parameter [ 7: 4] dupINTR = `dup1INTR;               // DUP11 Interrupt

   //
   // DUP Register Addresses
   //

   localparam [18:35] rxcsrADDR  = dupADDR + `rxcsrOFFSET;      // RXCSR Register
   localparam [18:35] rxdbufADDR = dupADDR + `rxdbufOFFSET;     // RXDBUF Register
   localparam [18:35] parcsrADDR = dupADDR + `parcsrOFFSET;     // PARCSR Register
   localparam [18:35] txcsrADDR  = dupADDR + `txcsrOFFSET;      // TXCSR Register
   localparam [18:35] txdbufADDR = dupADDR + `txdbufOFFSET;     // TXDBUF Register

   //
   // Device Address and Flags
   //

   wire         devREAD   = `devREAD(unibus.devADDRI);  // Read Cycle
   wire         devWRITE  = `devWRITE(unibus.devADDRI); // Write Cycle
   wire         devPHYS   = `devPHYS(unibus.devADDRI);  // Physical reference
   wire         devIO     = `devIO(unibus.devADDRI);    // IO Cycle
   wire         devWRU    = `devWRU(unibus.devADDRI);   // WRU Cycle
   wire         devVECT   = `devVECT(unibus.devADDRI);  // Read interrupt vector
   wire [14:17] devDEV    = `devDEV(unibus.devADDRI);   // Device Number
   wire [18:35] devADDR   = `devADDR(unibus.devADDRI);  // Device Address
   wire         devHIBYTE = `devHIBYTE(unibus.devADDRI);// Device High Byte
   wire         devLOBYTE = `devLOBYTE(unibus.devADDRI);// Device Low Byte

   //
   // DUP Interrupt Vectors
   //

   localparam [18:35] dupRXVECT = dupVECT;              // DUP11 RX Interrupt Vector
   localparam [18:35] dupTXVECT = dupVECT + 18'd4;      // DUP11 TX Interrupt Vector

   //
   // Read/Write Decoding
   //

   wire dupREAD  = /*FIXME: unibus.devREQI & */devREAD  & devIO & devPHYS & !devWRU & !devVECT & (devDEV == dupDEV);
   wire dupWRITE = /*FIXME: unibus.devREQI & */devWRITE & devIO & devPHYS & !devWRU & !devVECT & (devDEV == dupDEV);
   wire vectREAD = unibus.devREQI & devREAD  & devIO & devPHYS & !devWRU &  devVECT & (devDEV == dupDEV);

   //
   // Address Decoding
   //

   wire rxcsrREAD   = dupREAD  & (devADDR == rxcsrADDR);
   wire rxcsrWRITE  = dupWRITE & (devADDR == rxcsrADDR);
   wire rxdbufREAD  = dupREAD  & (devADDR == rxdbufADDR);
   wire parcsrWRITE = dupWRITE & (devADDR == parcsrADDR);
   wire txcsrREAD   = dupREAD  & (devADDR == txcsrADDR);
   wire txcsrWRITE  = dupWRITE & (devADDR == txcsrADDR);
   wire txdbufREAD  = dupREAD  & (devADDR == txdbufADDR);
   wire txdbufWRITE = dupWRITE & (devADDR == txdbufADDR);

   //
   // Big-endian to little-endian data bus swap
   //

   wire [35: 0] dupDATAI = unibus.devDATAI[0:35];

   //
   // RXCSR Register
   //

   wire [15: 0] regRXCSR;

   wire dupDSCA   = `dupRXCSR_DSCA(regRXCSR);
   wire dupRXIE   = `dupRXCSR_RXIE(regRXCSR);
   wire dupDSCIE  = `dupRXCSR_DSCIE(regRXCSR);
   wire dupRXEN   = `dupRXCSR_RXEN(regRXCSR);

   //
   // RXDBUF Register
   //

   wire [15: 0] regRXDBUF;

   //
   // PARCSR Register
   //

   wire [15: 0] regPARCSR;
   wire         dupDECMD  = `dupPARCSR_DECMD(regPARCSR);
   wire         dupCRCI   = `dupPARCSR_CRCI(regPARCSR);

   //
   // TXCSR Register
   //

   wire [15: 0] regTXCSR;
   wire         dupMCO  =   `dupTXCSR_MCO(regTXCSR);
   wire [12:11] dupMSEL =   `dupTXCSR_MSEL(regTXCSR);
   wire         dupMDI  =   `dupTXCSR_MDI(regTXCSR);
   wire         dupINIT =   `dupTXCSR_INIT(regTXCSR);
   wire         dupTXIE =   `dupTXCSR_TXIE(regTXCSR);
   wire         dupSEND =   `dupTXCSR_SEND(regTXCSR);

   //
   // TXDBUF Register
   //

   wire [15: 0] regTXDBUF;
   wire         dupTXABRT = `dupTXDBUF_TXABRT(regTXDBUF);
   wire         dupTXEOM  = `dupTXDBUF_TXEOM(regTXDBUF);
   wire         dupTXSOM  = `dupTXDBUF_TXSOM(regTXDBUF);
   wire [ 7: 0] dupTXDAT  = `dupTXDBUF_TXDAT(regTXDBUF);

   //
   // Misc signals
   //

   wire dupRXDONE;                      // RXCSR[RXDONE]
   wire dupRXACT;                       // RXCSR[RXACT]
   wire dupRXCRC;                       // TXDBUF[RXCRC]
   wire dupTXCRC;                       // TXDBUF[TXCRC]
   wire dupMNTT;                        // TXDBUF[MNTT]
   wire dupTXDONE;                      // TXCSR[TXDONE]
   wire dupTXACT;                       // TXCSR[TXACT]
   wire dupMDO;                         // TXCSR[MDO]
   wire dupTXDLE;                       // TXCSR[TXDLE]

   //
   // RXCSR
   //
   // Receiver Control and Status Register
   //

   DUPRXCSR RXCSR (
      .clk          (clk),
      .rst          (rst),
      .devLOBYTE    (devLOBYTE),
      .devHIBYTE    (devHIBYTE),
      .rxdbufREAD   (rxdbufREAD),
      .rxcsrREAD    (rxcsrREAD),
      .rxcsrWRITE   (rxcsrWRITE),
      .dupDATAI     (dupDATAI),
      .dupW3        (dupW3),
      .dupW5        (dupW5),
      .dupW6        (dupW6),
      .dupRI        (dupRI),
      .dupCTS       (dupCTS),
      .dupDCD       (dupDCD),
      .dupDSR       (dupDSR),
      .dupRTS       (dupRTS),
      .dupDTR       (dupDTR),
      .dupINIT      (dupINIT),
      .dupRXACT     (dupRXACT),
      .dupRXDONE    (dupRXDONE),
      .regRXCSR     (regRXCSR)
   );

   //
   // PARCSR
   //
   // Parameter Control and Status Register
   //

   DUPPARCSR PARCSR (
      .clk          (clk),
      .rst          (rst),
      .devLOBYTE    (devLOBYTE),
      .devHIBYTE    (devHIBYTE),
      .parcsrWRITE  (parcsrWRITE),
      .dupINIT      (dupINIT),
      .dupDATAI     (dupDATAI),
      .regPARCSR    (regPARCSR)
   );

   //
   // TXCSR
   //
   // Transmitter Control and Status Register
   //

   DUPTXCSR TXCSR (
      .clk          (clk),
      .rst          (rst),
      .devRESET     (unibus.devRESET),
      .devLOBYTE    (devLOBYTE),
      .devHIBYTE    (devHIBYTE),
      .txdbufWRITE  (txdbufWRITE),
      .txcsrWRITE   (txcsrWRITE),
      .dupDATAI     (dupDATAI),
      .dupMDO       (dupMDO),
      .dupTXDLE     (dupTXDLE),
      .dupTXACT     (dupTXACT),
      .dupTXDONE    (dupTXDONE),
      .regTXCSR     (regTXCSR)
   );

   //
   // TXCSR
   //
   // Transmitter Data Buffer
   //

   DUPTXDBUF TXDBUF (
      .clk          (clk),
      .rst          (rst),
      .devLOBYTE    (devLOBYTE),
      .devHIBYTE    (devHIBYTE),
      .txdbufWRITE  (txdbufWRITE),
      .dupINIT      (dupINIT),
      .dupDATAI     (dupDATAI),
      .dupRXCRC     (dupRXCRC),
      .dupTXCRC     (dupTXCRC),
      .dupMNTT      (dupMNTT),
      .regTXDBUF    (regTXDBUF)
   );

   //
   // DUPCLK
   //
   // Transmitter and Receiver Clock Generator
   //

   wire dupRXCEN;
   wire dupTXCEN;

   DUPCLK uDUPCLK (
      .clk          (clk),
      .rst          (rst),
      .dupMSEL      (dupMSEL),
      .dupMCO       (dupMCO),
      .dupMNTT      (dupMNTT),
      .dupCLK       (dupCLK),
      .dupRXC       (dupRXC),
      .dupTXC       (dupTXC),
      .dupRXCEN     (dupRXCEN),
      .dupTXCEN     (dupTXCEN)
   );

   //
   // DUPTX
   //
   // Transmitter State Machine
   //

   DUPTX uDUPTX (
      .clk          (clk),
      .rst          (rst),
      .dupINIT      (dupINIT),
      .dupDECMD     (dupDECMD),
      .dupCRCI      (dupCRCI),
      .dupMSEL      (dupMSEL),
      .dupSEND      (dupSEND),
      .dupTXABRT    (dupTXABRT),
      .dupTXEOM     (dupTXEOM),
      .dupTXSOM     (dupTXSOM),
      .dupTXDAT     (dupTXDAT),
      .dupTXCEN     (dupTXCEN),
      .dupRXCEN     (dupRXCEN),
      .dupTXDBUFWR  (txdbufWRITE & devLOBYTE),
      .dupTXDONE    (dupTXDONE),
      .dupMDO       (dupMDO),
      .dupTXCRC     (dupTXCRC),
      .dupTXDLE     (dupTXDLE),
      .dupTXACT     (dupTXACT),
      .dupTXD       (dupTXD),
      .dupTXLOAD    (dupTXLOAD),
      .dupTXABORT   (dupTXABORT),
      .dupTXBYTE    (dupTXBYTE)
   );

   //
   // DUPRX
   //
   // Receiver State Machine
   //

   DUPRX uDUPRX (
      .clk          (clk),
      .rst          (rst),
      .devLOBYTE    (devLOBYTE),
      .rxdbufREAD   (rxdbufREAD),
      .dupINIT      (dupINIT),
      .dupMSEL      (dupMSEL),
      .dupRXEN      (dupRXEN),
      .dupMDI       (dupMDI),
      .dupRXCEN     (dupRXCEN),
      .dupTXCEN     (dupTXCEN),
      .dupTXD       (dupTXD),
      .dupRXD       (dupRXD),
      .dupRXDONE    (dupRXDONE),
      .dupRXACT     (dupRXACT),
      .dupRXCRC     (dupRXCRC),
      .regRXCSR     (regRXCSR),
      .regPARCSR    (regPARCSR),
      .regRXDBUF    (regRXDBUF)
   );

   //
   // RXINTR
   //
   // Receiver Interrupt Controller
   //
   // The receiver interrupt has priority over the transmitter interrupt.
   //

   wire dupRXINTR;
   wire dupPRIACT;
   DUPINTR uRXINTR (
      .clk        (clk),
      .rst        (rst),
      .init       (dupINIT),
      .vect       (vectREAD),
      .statrw     (rxcsrREAD | rxdbufREAD),
      .trig       ((dupRXIE & dupRXDONE) | (dupDSCIE & dupDSCA)),
      .secinh     (1'b0),
      .priact     (dupPRIACT),
      .intr       (dupRXINTR)
   );

   //
   // TXINTR
   //
   // Transmitter Interrupt Controller
   //

   wire dupTXINTR;
   DUPINTR uTXINTR (
      .clk        (clk),
      .rst        (rst),
      .init       (dupINIT),
      .vect       (vectREAD),
      .statrw     (txdbufWRITE),
      .trig       (dupTXIE & dupTXDONE),
      .secinh     (dupPRIACT),
      .priact     (),
      .intr       (dupTXINTR)
   );

   //
   // Interrupt Request
   //

   assign unibus.devINTRO = dupTXINTR | dupRXINTR ? dupINTR : 4'b0;

   //
   // Generate Bus ACK
   //

   assign unibus.devACKO = (rxcsrREAD  | rxcsrWRITE  |
                            rxdbufREAD | parcsrWRITE |
                            txcsrREAD  | txcsrWRITE  |
                            txdbufREAD | txdbufWRITE |
                            vectREAD);

   //
   // Bus Mux and little-endian to big-endian bus swap
   //

   always @*
     begin
        unibus.devDATAO = 0;
        if (rxcsrREAD)
          unibus.devDATAO = {20'b0, regRXCSR};
        if (rxdbufREAD)
          unibus.devDATAO = {20'b0, regRXDBUF};
        if (txcsrREAD)
          unibus.devDATAO = {20'b0, regTXCSR};
        if (txdbufREAD)
          unibus.devDATAO = {20'b0, regTXDBUF};
        if (vectREAD)
          if (dupRXINTR)
            unibus.devDATAO = {20'b0, dupRXVECT[20:35]};
          else
            unibus.devDATAO = {20'b0, dupTXVECT[20:35]};
     end

   //
   // Bus Interface
   //

   assign unibus.devACLO  = 0;                          // Power fail (not implemented)
   assign unibus.devREQO  = 0;                          // Request out (DUP11 is not an initiator)
   assign unibus.devADDRO = 0;                          // Address out (DUP11 is not an initiator)

`ifndef SYNTHESIS

   integer file;

   //
   // String sizes in bytes
   //

   localparam DEVNAME_SZ = 5,
              REGNAME_SZ = 6;

   //
   // Initialize log file
   //

   initial
     begin
        file = $fopen("dupstatus.txt", "w");
        $fwrite(file, "[%11.3f] DUP11: Initialized.\n", $time/1.0e3);
        $fflush(file);
     end

   //
   // Read RXCSR
   //

   PRINT_DEV_REG_ON_RD #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) RXCSR_RD (
       .clk             (clk),
       .devRD           (rxcsrREAD),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .regVAL          (regRXCSR),
       .devNAME         ("DUP11"),
       .regNAME         ("RXCSR "),
       .file            (file)
   );

   //
   // Read RXDBUF
   //

   PRINT_DEV_REG_ON_RD #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) RXDBUF_RD (
       .clk             (clk),
       .devRD           (rxdbufREAD),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .regVAL          (regRXDBUF),
       .devNAME         ("DUP11"),
       .regNAME         ("RXDBUF"),
       .file            (file)
   );

   //
   // Read TXCSR
   //

   PRINT_DEV_REG_ON_RD #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) TXCSR_RD (
       .clk             (clk),
       .devRD           (txcsrREAD),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .regVAL          (regTXCSR),
       .devNAME         ("DUP11"),
       .regNAME         ("TXCSR "),
       .file            (file)
   );

   //
   // Read TXDBUF
   //

   PRINT_DEV_REG_ON_RD #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) TXDBUF_RD (
       .clk             (clk),
       .devRD           (txdbufREAD),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .regVAL          (regTXDBUF),
       .devNAME         ("DUP11"),
       .regNAME         ("TXDBUF"),
       .file            (file)
   );

   //
   // Read Interrupt Vector
   //

   PRINT_DEV_REG_ON_RD #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) VECT_RD (
       .clk             (clk),
       .devRD           (vectREAD),
       .devHIBYTE       (1'b0),
       .devLOBYTE       (1'b0),
       .regVAL          (dupRXINTR ? dupRXVECT[20:35] : dupTXVECT[20:35]),
       .devNAME         ("DUP11"),
       .regNAME         ("VECT  "),
       .file            (file)
   );

   //
   // Write RXCSR
   //

   PRINT_DEV_REG_ON_WR #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) RXCSR_WR (
       .clk             (clk),
       .devWR           (rxcsrWRITE),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .devDATA         (dupDATAI[15:0]),
       .regVAL          (regRXCSR),
       .devNAME         ("DUP11"),
       .regNAME         ("RXCSR "),
       .file            (file)
   );

   //
   // Write PARCSR
   //

   PRINT_DEV_REG_ON_WR #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) PARCSR_WR (
       .clk             (clk),
       .devWR           (parcsrWRITE),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .devDATA         (dupDATAI[15:0]),
       .regVAL          (regPARCSR),
       .devNAME         ("DUP11"),
       .regNAME         ("PARCSR"),
       .file            (file)
   );

   //
   // Write TXCSR
   //

   PRINT_DEV_REG_ON_WR #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) TXCSR_WR (
       .clk             (clk),
       .devWR           (txcsrWRITE),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .devDATA         (dupDATAI[15:0]),
       .regVAL          (regTXCSR),
       .devNAME         ("DUP11"),
       .regNAME         ("TXCSR "),
       .file            (file)
   );

   //
   // Write TXDBUF
   //

   PRINT_DEV_REG_ON_WR #(
       .DEVNAME_SZ      (DEVNAME_SZ),
       .REGNAME_SZ      (REGNAME_SZ)
   ) TXDBUF_WR (
       .clk             (clk),
       .devWR           (txdbufWRITE),
       .devHIBYTE       (devHIBYTE),
       .devLOBYTE       (devLOBYTE),
       .devDATA         (dupDATAI[15:0]),
       .regVAL          (regTXDBUF),
       .devNAME         ("DUP11"),
       .regNAME         ("TXDBUF"),
       .file            (file)
   );

`endif

endmodule

//
// DUP11 Line Bridge
//
// Details
//  This connects the DUP11 to the console instead of a modem so that the
//  console can carry the synchronous line over TCP/IP (DDCMP over TCP, as
//  SIMH and PyDECnet do it).
//
//  Transmit: every character the DUP11 transmitter loads into its shifter
//   (sync characters, data and the hardware CRC) is written to the TX FIFO.
//   The console reads the FIFO, finds the DDCMP messages and sends them.
//   An abort (transmitter underrun) is written as an entry with the abort
//   flag set.
//
//  Receive: the console writes complete DDCMP messages (with leading sync
//   characters) to the RX FIFO.  They are shifted into the DUP11 receiver
//   serially, LSB first, so the DUP11's own sync detection and CRC checking
//   are used.  When the RX FIFO is empty the line idles with sync fill, as a
//   real DDCMP line does.
//
//  Clock: this module is the modem.  It supplies the transmit and receive
//   clocks at the selected bit rate.
//
//  The FIFOs are cleared and the line is held idle when the bridge is
//   disabled.
//

module DUPLINE (
      input  wire         clk,          // Clock
      input  wire         rst,          // Reset
      input  wire         lineEN,       // Line bridge enable
      input  wire [ 3: 0] lineSPEED,    // Line speed select
      // DUP11 transmitter tap
      input  wire         dupTXLOAD,    // Byte loaded into the shifter
      input  wire         dupTXABORT,   // Abort loaded into the shifter
      input  wire [ 7: 0] dupTXBYTE,    // Byte loaded into the shifter
      // Console TX FIFO interface
      input  wire         txPOP,        // Remove the head of the TX FIFO
      output wire [ 7: 0] txDATA,       // Head of the TX FIFO
      output wire         txABORT,      // Head of the TX FIFO is an abort
      output wire         txEMPTY,      // TX FIFO empty
      output reg          txOVF,        // TX FIFO overflowed (sticky)
      input  wire         txCLROVF,     // Clear TX FIFO overflow
      // Console RX FIFO interface
      input  wire         rxPUSH,       // Write rxDATA to the RX FIFO
      input  wire [ 7: 0] rxDATA,       // RX data
      output wire         rxFULL,       // RX FIFO full
      output wire         rxEMPTY,      // RX FIFO empty
      // Line
      output reg          lineCLK,      // Transmit and receive clock
      output reg          lineRXD       // Receive data
   );

   localparam [7:0] SYN = 8'h96;        // DDCMP sync character

   //
   // Bit timing
   //
   // A fractional N divider makes the bit rates exact on average.  Each
   // carry toggles lineCLK, so the carry rate is twice the bit rate.  Each
   // edge is within one clock of where it should be.
   //
   // The increments use integer arithmetic.  Quartus 18.1 gives the value 1,
   // without a warning, for a real expression that uses a parameter name.
   //

   localparam integer CLKDIV = 2;       // Carries per bit

   localparam [63:0] INCR_00 = (((64'd1 << 32) * CLKDIV *    9600 + `CLKFRQ / 2) / `CLKFRQ);   // 0
   localparam [63:0] INCR_01 = (((64'd1 << 32) * CLKDIV *   19200 + `CLKFRQ / 2) / `CLKFRQ);   // 1
   localparam [63:0] INCR_02 = (((64'd1 << 32) * CLKDIV *   38400 + `CLKFRQ / 2) / `CLKFRQ);   // 2
   localparam [63:0] INCR_03 = (((64'd1 << 32) * CLKDIV *   56000 + `CLKFRQ / 2) / `CLKFRQ);   // 3
   localparam [63:0] INCR_04 = (((64'd1 << 32) * CLKDIV *   64000 + `CLKFRQ / 2) / `CLKFRQ);   // 4
   localparam [63:0] INCR_05 = (((64'd1 << 32) * CLKDIV *  128000 + `CLKFRQ / 2) / `CLKFRQ);   // 5
   localparam [63:0] INCR_06 = (((64'd1 << 32) * CLKDIV *  256000 + `CLKFRQ / 2) / `CLKFRQ);   // 6
   localparam [63:0] INCR_07 = (((64'd1 << 32) * CLKDIV *  500000 + `CLKFRQ / 2) / `CLKFRQ);   // 7
   localparam [63:0] INCR_08 = (((64'd1 << 32) * CLKDIV * 1000000 + `CLKFRQ / 2) / `CLKFRQ);   // 8

   reg [31:0] incr;

   always @(posedge clk)
     begin
        case (lineSPEED)
          4'd0   : incr <= INCR_00[31:0];
          4'd1   : incr <= INCR_01[31:0];
          4'd2   : incr <= INCR_02[31:0];
          4'd3   : incr <= INCR_03[31:0];
          4'd4   : incr <= INCR_04[31:0];
          4'd5   : incr <= INCR_05[31:0];
          4'd6   : incr <= INCR_06[31:0];
          4'd7   : incr <= INCR_07[31:0];
          4'd8   : incr <= INCR_08[31:0];
          default: incr <= INCR_00[31:0];
        endcase
     end

   //
   // Fractional N divider
   //

   reg [31:0] accum;
   reg        carry;

   always @(posedge clk)
     begin
        if (rst | !lineEN)
          begin
             {carry, accum} <= 33'b0;
             lineCLK        <= 0;
          end
        else
          begin
             {carry, accum} <= {1'b0, accum} + {1'b0, incr};
             if (carry)
               lineCLK <= !lineCLK;
          end
     end

   //
   // The DUP11 transmitter shifts on the rising edge of the clock and the
   // receiver samples on the falling edge, so the receive data changes on
   // the rising edge.
   //

   wire lineRISE = lineEN & carry & !lineCLK;

   //
   // TX FIFO
   //
   // The FIFO's output register is updated one clock after a write into an
   // empty FIFO and one clock after a read, so the FIFO is reported empty
   // for that clock.  Otherwise a read in that clock would see stale data.
   //

   wire txFULL;
   wire txFEMPTY;
   reg  txSETTLE;
   wire txPUSH = lineEN & (dupTXLOAD | dupTXABORT);

   always @(posedge clk)
     begin
        if (rst)
          txSETTLE <= 1;
        else
          txSETTLE <= txFEMPTY | txPOP;
     end

   assign txEMPTY = txFEMPTY | txSETTLE;

   FIFO #(
      .SIZE     (1024),
      .WIDTH    (9)
   ) uTXFIFO (
      .clk      (clk),
      .rst      (rst),
      .clr      (!lineEN),
      .clken    (1'b1),
      .rd       (txPOP & !txEMPTY),
      .wr       (txPUSH & !txFULL),
      .in       ({dupTXABORT, dupTXBYTE}),
      .out      ({txABORT, txDATA}),
      .full     (txFULL),
      .empty    (txFEMPTY)
   );

   always @(posedge clk)
     begin
        if (rst | !lineEN | txCLROVF)
          txOVF <= 0;
        else if (txPUSH & txFULL)
          txOVF <= 1;
     end

   //
   // RX FIFO
   //

   reg  [2:0] bitcnt;
   reg  [7:0] rxSHIFT;
   wire [7:0] rxOUT;
   reg        rxSETTLE;
   wire       rxAVAIL = !rxEMPTY & !rxSETTLE;
   wire       rxPOP   = lineRISE & (bitcnt == 0) & rxAVAIL;
   wire [7:0] rxNEXT  = rxAVAIL ? rxOUT : SYN;

   always @(posedge clk)
     begin
        if (rst)
          rxSETTLE <= 1;
        else
          rxSETTLE <= rxEMPTY | rxPOP;
     end

   FIFO #(
      .SIZE     (1024),
      .WIDTH    (8)
   ) uRXFIFO (
      .clk      (clk),
      .rst      (rst),
      .clr      (!lineEN),
      .clken    (1'b1),
      .rd       (rxPOP),
      .wr       (rxPUSH & lineEN & !rxFULL),
      .in       (rxDATA),
      .out      (rxOUT),
      .full     (rxFULL),
      .empty    (rxEMPTY)
   );

   //
   // Receive serializer (LSB first)
   //

   always @(posedge clk)
     begin
        if (rst | !lineEN)
          begin
             bitcnt  <= 0;
             rxSHIFT <= 0;
             lineRXD <= 1;
          end
        else if (lineRISE)
          begin
             if (bitcnt == 0)
               begin
                  lineRXD <= rxNEXT[0];
                  rxSHIFT <= {1'b0, rxNEXT[7:1]};
                  bitcnt  <= 7;
               end
             else
               begin
                  lineRXD <= rxSHIFT[0];
                  rxSHIFT <= {1'b0, rxSHIFT[7:1]};
                  bitcnt  <= bitcnt - 1'b1;
               end
          end
     end

endmodule
