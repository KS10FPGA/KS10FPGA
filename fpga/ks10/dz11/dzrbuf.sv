////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   DZ-11 Receiver Buffer (RBUF)
//
// Details
//   This is an implements the DZ11 RBUF Register.
//
// File
//   dzrbuf.sv
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2012-2023 Rob Doyle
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

module DZRBUF (
      input  wire        clk,                   // Clock
      input  wire        rst,                   // Reset
      input  wire        clr,                   // Clear
      input  wire        csrMSE,                // CSR[MSE]
      input  wire        csrSAE,                // CSR[SAE]
      input  wire [ 7:0] uartRXFRME,            // UART framing error
      input  wire [ 7:0] uartRXPARE,            // UART parity error
      input  wire [ 7:0] uartRXDATA[7:0],       // UART data
      input  wire [ 7:0] uartRXFULL,            // UART full
      output reg  [ 7:0] uartRXCLR,             // UART clear
      input  wire        rbufREAD,              // RBUF read
      output wire        rbufRDONE,             // RBUF is empty
      output reg         rbufSA,                // RBUF Silo Alarm
      output wire [15:0] regRBUF                // RBUF output
   );

   //
   // UART receiver scanner
   //
   // Details
   //  This just increments the RX scan signal when Master Scan Enable (MSE) is
   //  asserted.
   //
   // Trace
   //  M7819/S9/E105
   //

   logic [2:0] rxSCAN;

   always_ff @(posedge clk)
     begin
        if (rst)
          rxSCAN <= 0;
        else if (csrMSE)
          rxSCAN <= rxSCAN + 1'b1;
     end

   //
   // FIFO read
   //
   // Details
   //  The FIFO state is updated after the read to RBUF.
   //

   logic rd;
   EDGETRIG #(
      .POSEDGE  (0)
   ) uFIFOREAD (
       .clk     (clk),
       .rst     (rst),
       .clken   (1'b1),
       .i       (rbufREAD),
       .o       (rd)
   );

   //
   // FIFO write
   //
   // Details
   //  The FIFO written when the scanner detects a receiver full
   //

   wire wr = uartRXFULL[rxSCAN] & csrMSE;

   //
   // Delayed write
   //
   // Details:
   //  RBUF[OVRE] is updated after the FIFO write so that the FIFO status
   //  has been updated.
   //

   logic wr_dly;

   always_ff @(posedge clk)
     begin
        if (rst)
          wr_dly <= 0;
        else
          wr_dly <= wr;
     end

   //
   // UART Receiver Interface
   //
   // Details:
   //  If the currently scannned UART receiver is full, write the UART receiver
   //  data into the FIFO, and clear the UART full flag for that UART.
   //

   always_comb
     begin
        if (uartRXFULL[rxSCAN] & csrMSE)
          case (rxSCAN)
            0: uartRXCLR = 8'b0000_0001;
            1: uartRXCLR = 8'b0000_0010;
            2: uartRXCLR = 8'b0000_0100;
            3: uartRXCLR = 8'b0000_1000;
            4: uartRXCLR = 8'b0001_0000;
            5: uartRXCLR = 8'b0010_0000;
            6: uartRXCLR = 8'b0100_0000;
            7: uartRXCLR = 8'b1000_0000;
          endcase
        else
          uartRXCLR = 8'b0000_0000;
     end

   //
   // Receive data SILO
   //
   // Trace
   //  M7819/S11/E57
   //  M7819/S11/E58
   //  M7819/S11/E59
   //  M7819/S11/E60
   //

   logic        full;
   logic        empty;
   logic [14:0] readDATA;
   logic [14:0] uartWORD;

   assign uartWORD = {1'b0, uartRXFRME[rxSCAN], uartRXPARE[rxSCAN], 1'b0, rxSCAN, uartRXDATA[rxSCAN]};

   //
   // Only remove an entry from the silo when the RBUF word that was just read
   // had DVAL set, i.e. the CPU actually received that character.
   //

   logic [15:0] rbufHOLD;
   wire pop = rd & rbufHOLD[15];

   //
   // RBUF[OVRE] and the last silo position
   //
   // Details
   //  The DZ11 silo holds 64 characters plus one more in its last position.
   //  When the silo is full a new character overwrites the character in the
   //  last position and is flagged with OVRE.  DSDZA TEST 27 sends 66
   //  characters and expects to read characters 1-64, then character 66
   //  with DVAL and OVRE set (65 is "clobbered"), then an empty silo.
   //
   //  The FIFO below holds the first 64 characters.  ovfWORD is the last
   //  position.  When a read makes room in the FIFO, ovfWORD is pushed into
   //  the FIFO behind the other characters, so the order is kept.
   //
   //  Previously the FIFO counted only 64 characters.  The 66th character
   //  was written to the FIFO's unused slot with OVRE but was never counted,
   //  so after 64 reads DVAL was clear while the output showed character 66
   //  with OVRE (DSDZA "RX STATUS NOT CORRECT" 040102 for 140102).
   //

   logic        ovfVALID;
   logic [14:0] ovfWORD;

   wire ovfPUSH = pop & ovfVALID;                       // Move last position into FIFO
   wire ovfLOAD = wr & full & (ovfPUSH | !pop);         // New character overwrites last position

   wire        fifoWR = ovfPUSH | (wr & !ovfLOAD);
   wire [14:0] fifoIN = ovfPUSH ? ovfWORD : uartWORD;

   always_ff @(posedge clk)
     begin
        if (rst | clr)
          begin
             ovfVALID <= 0;
             ovfWORD  <= 0;
          end
        else if (ovfLOAD)
          begin
             ovfVALID <= 1;
             ovfWORD  <= uartWORD | 15'o40000;
          end
        else if (ovfPUSH)
          ovfVALID <= 0;
     end

   FIFO #(
      .SIZE     (65),
      .WIDTH    (15)
   ) RBUF (
      .clk      (clk),
      .rst      (rst),
      .clr      (clr),
      .clken    (1'b1),
      .rd       (pop),
      .wr       (fifoWR),
      .in       (fifoIN),
      .out      (readDATA),
      .full     (full),
      .empty    (empty)
   );

   //
   // RBUF[RDONE]
   //
   // Details
   //  RDONE is asserted when the FIFO is not empty.
   //

   assign rbufRDONE = !empty;

   //
   // RBUF[DVAL]
   //  This is DV on the schematic.
   //
   // Trace
   //  M7819/S9/E85
   //

   // DVAL must describe the word now at the FIFO output.  The FIFO output is
   // registered one clock after the pointers move, so register !empty on
   // every clock.  Previously DVAL was loaded on the read pulse itself, i.e.
   // from the state before the pop, so after the last character was read
   // DVAL stayed set and the next RBUF read (TOPS-20 reads until DVAL=0)
   // returned a stale word as a second character.
   //

   logic rbufDVAL;

   always_ff @(posedge clk)
     begin
        if (rst | clr)
          rbufDVAL <= 0;
        else
          rbufDVAL <= !empty;
     end

   //
   // SILO Alarm Counter
   //
   // Details
   //  This increments every time a character is stored in the FIFO. The
   //  counter is reset by a rbufREAD.  This is not the FIFO depth.
   //
   //  When the SA flag is asserted, the FIFO must be emptied because the SA
   //  flag will only asserted again when another 16 characters are written
   //  to the FIFO. If the software doesn't empty the FIFO, the SA will be
   //  incorrect.
   //
   // Trace
   //  M7819/S9/E79
   //

   logic [0:4] countSA;

   always_ff @(posedge clk)
     begin
        if (rst | clr | rd | !csrSAE)
          countSA <= 0;
        else if (wr)
          countSA <= countSA + 1'b1;
     end

   //
   // SILO Alarm (SA)
   //
   // The Silo Alarm is a asserted when the 16th word is written to the FIFO.
   // The Silo Alarm is negated after reading the RBUF or clearing SAE.
   //
   // Trace
   //  M7819/S9/E77
   //

   always_ff @(posedge clk)
     begin
        if (rst | clr | rd | !csrSAE)
          rbufSA <= 0;
        else if (countSA == 16)
          rbufSA <= 1;
     end

   //
   // RBUF Register
   //
   // Details
   //  RBUF is read only and can only be read as a word.
   //
   //  RBUF[DVAL] is the FIFO Status.  Everything else is read from the FIFO.
   //

   //  The value presented to the bus is held constant for the whole RBUF read
   //  (rbufHOLD only loads while RBUF is not being read).  A character that
   //  arrives during a read that returned DVAL=0 therefore stays in the silo
   //  for the next read instead of being popped unseen (see 'pop' above).
   //

   //  After a pop the FIFO output and DVAL take one clock to update, so the
   //  held value reads as empty (DVAL=0) until they have settled.
   //

   logic popSETTLE;

   always_ff @(posedge clk)
     begin
        if (rst | clr)
          popSETTLE <= 0;
        else
          popSETTLE <= pop;
     end

   always_ff @(posedge clk)
     begin
        if (rst | clr | pop)
          rbufHOLD <= 0;
        else if (!rbufREAD & !popSETTLE)
          rbufHOLD <= {rbufDVAL, readDATA};
     end

   assign regRBUF = rbufHOLD;

endmodule
