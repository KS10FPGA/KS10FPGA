////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   CH11 Chaosnet Interface
//
// Details
//   This is the Unibus Chaosnet interface that MIT used on its KS10 ITS
//   machines.  The registers are described in the ITS sources (ch11.defs1)
//   and in AI Memo 628 ("Chaosnet").  The behaviour follows the ITS driver
//   (chaos.292) and the SIMH CH11 model (pdp11_ch.c).
//
//   The real CH11 drove a coaxial Chaosnet cable.  This one gives its
//   packets to the console program instead, which sends them over UDP
//   (CHUDP, as SIMH does).  The FPGA keeps one transmit and one receive
//   packet buffer and does the register behaviour.  The console adds the
//   source address and the check word to transmitted packets, and checks
//   and filters received packets.
//
//   Registers (UBA3):
//
//     764140  CSR  read/write
//                  [0]  BSY  transmit in progress (RO)
//                  [1]  LUP  loopback (RW)
//                  [2]  SPY  receive packets for any destination (RW)
//                  [3]  RCL  clear the receiver (WO)
//                  [4]  REN  receive interrupt enable (RW)
//                  [5]  TEN  transmit interrupt enable (RW)
//                  [6]  TAB  transmit aborted (RO, always 0 here)
//                  [7]  TDN  transmit done (RO)
//                  [8]  TCL  clear the transmitter (WO)
//                  [12:9] LOST count (RO)
//                  [13] RST  reset (WO)
//                  [14] ERR  check word error (RO)
//                  [15] RDN  receive done (RO)
//     764142  read: MYN (my node address); write: WBF (next transmit word)
//     764144  RBF  read the next received word
//     764146  RBC  received bit count - 1 (7777 once every word is read)
//     764152  XMT  reading this starts the transmission; returns MYN
//
//   The other three registers read as 0 and ignore writes.
//
//   Transmit: the first WBF write after TDN restarts the buffer and clears
//   TDN.  Reading XMT hands the buffer to the console (BSY).  When the
//   console has sent it, BSY clears and TDN sets.
//
//   Receive: the console fills the receive buffer, including the three
//   trailer words (destination, source, check), only while RDN is clear,
//   and then commits it, which sets RDN.  RDN stays set until RCL.
//
//   Interrupt request = (RDN & REN) | (TDN & TEN).  It is a level: ITS
//   clears REN and TEN in its interrupt handler.
//
// File
//   ch11.sv
//
////////////////////////////////////////////////////////////////////////////////
//
// This source file is part of the KS10 FPGA project and may be used and
// distributed under the terms of the GNU Lesser General Public License
// version 2.1, like the rest of the project.
//
////////////////////////////////////////////////////////////////////////////////

`default_nettype none
`timescale 1ns/1ps

`include "ch11.vh"
`include "../uba/ubabus.vh"

module CH11 (
      unibus.device        unibus,              // Unibus connection
      // Console interface
      input  wire  [15: 0] chNODE,              // My node address
      output logic         chTXRDY,             // A packet is waiting to be sent (BSY)
      output logic [ 8: 0] chTXLEN,             // Words in that packet
      output logic [15: 0] chTXDATA,            // Next word of that packet
      output logic         chTXHVLD,            // chTXDATA is up to date
      input  wire          chTXPOP,             // Console has read chTXDATA
      input  wire          chTXDONE,            // Console has sent the packet
      output logic         chRXFREE,            // The receive buffer is free (RDN clear)
      input  wire  [15: 0] chRXDATA,            // Received word
      input  wire          chRXPUSH,            // Store chRXDATA in the receive buffer
      input  wire          chRXCOMMIT,          // The received packet is complete
      input  wire          chRXERR,             // ... and its check word was bad
      input  wire          chRXRESET,           // Restart the receive buffer
      input  wire          chLOSTINC,           // A packet was lost
      output logic         chLUP,               // Loopback
      output logic         chSPY                // Receive packets for any destination
   );

   //
   // Bus Interface
   //

   wire         clk      = unibus.clk;          // Clock
   wire         rst      = unibus.rst;          // Reset
   wire         devRESET = unibus.devRESET;     // Unibus reset (UBA INI)

   //
   // Programmable addresses
   //

   parameter [14:17] chDEV  = `ch1DEV;          // CH11 Device Number
   parameter [18:35] chADDR = `ch1ADDR;         // CH11 Base Address
   parameter [18:35] chVECT = `ch1VECT;         // CH11 Interrupt Vector
   parameter [ 7: 4] chINTR = `ch1INTR;         // CH11 Interrupt

   //
   // Register addresses
   //

   localparam [18:35] csrADDR = chADDR + `chCSROFFSET;
   localparam [18:35] mynADDR = chADDR + `chMYNOFFSET;
   localparam [18:35] rbfADDR = chADDR + `chRBFOFFSET;
   localparam [18:35] rbcADDR = chADDR + `chRBCOFFSET;
   localparam [18:35] xmtADDR = chADDR + `chXMTOFFSET;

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
   wire         devHIBYTE = `devHIBYTE(unibus.devADDRI);        // Device High Byte
   wire         devLOBYTE = `devLOBYTE(unibus.devADDRI);        // Device Low Byte

   wire [35: 0] chDATA36  = unibus.devDATAI[0:35];               // Unibus data is little-endian
   wire [15: 0] chDATAI   = chDATA36[15:0];

   //
   // Read/Write Decoding
   //

   wire         chSEL    = (devADDR[18:31] == chADDR[18:31]);   // 764140-764157
   wire         chREAD   = unibus.devREQI & devREAD  & devIO & devPHYS & !devWRU & !devVECT & (devDEV == chDEV) & chSEL;
   wire         chWRITE  = unibus.devREQI & devWRITE & devIO & devPHYS & !devWRU & !devVECT & (devDEV == chDEV) & chSEL;
   wire         vectREAD = unibus.devREQI & devREAD  & devIO & devPHYS & !devWRU &  devVECT & (devDEV == chDEV);

   wire         csrREAD  = chREAD  & (devADDR == csrADDR);
   wire         csrWRITE = chWRITE & (devADDR == csrADDR);
   wire         mynREAD  = chREAD  & (devADDR == mynADDR);
   wire         wbfWRITE = chWRITE & (devADDR == mynADDR);
   wire         rbfREAD  = chREAD  & (devADDR == rbfADDR);
   wire         rbcREAD  = chREAD  & (devADDR == rbcADDR);
   wire         xmtREAD  = chREAD  & (devADDR == xmtADDR);

   //
   // A Unibus cycle lasts several clocks.  Writes and XMT act on the first
   // clock of the cycle.  An RBF read moves to the next word when the cycle
   // ends, so the data stays the same for the whole cycle.
   //

   logic lastCSRWR;
   logic lastWBFWR;
   logic lastXMTRD;
   logic lastRBFRD;

   always_ff @(posedge clk)
     begin
        if (rst)
          begin
             lastCSRWR <= 0;
             lastWBFWR <= 0;
             lastXMTRD <= 0;
             lastRBFRD <= 0;
          end
        else
          begin
             lastCSRWR <= csrWRITE;
             lastWBFWR <= wbfWRITE;
             lastXMTRD <= xmtREAD;
             lastRBFRD <= rbfREAD;
          end
     end

   wire csrWR = csrWRITE & !lastCSRWR;
   wire wbfWR = wbfWRITE & !lastWBFWR;
   wire xmtRD = xmtREAD  & !lastXMTRD;
   wire rbfRD = !rbfREAD &  lastRBFRD;

   //
   // CSR command bits.  A byte write only changes the bits in that byte.
   //

   wire wrLO   = csrWR & devLOBYTE;
   wire wrHI   = csrWR & devHIBYTE;
   wire cmdRCL = wrLO & chDATAI[3];
   wire cmdTCL = wrHI & chDATAI[8];
   wire cmdRST = wrHI & chDATAI[13];
   wire clear  = rst | devRESET | cmdRST;

   //
   // Status
   //

   logic        regLUP;                         // Loopback
   logic        regSPY;                         // Spy
   logic        regREN;                         // Receive interrupt enable
   logic        regTEN;                         // Transmit interrupt enable
   logic        regTDN;                         // Transmit done
   logic        regBSY;                         // Transmit in progress
   logic        regRDN;                         // Receive done
   logic        regERR;                         // Check word error
   logic [ 3:0] regLOST;                        // Lost count

   //
   // Transmit buffer
   //

   logic [15:0] txRAM[0:255];                   // Transmit buffer
   logic [ 8:0] txPTR;                          // Words written by the KS10
   logic [ 7:0] txRDPTR;                        // Next word for the console
   logic [15:0] txHEAD;                         // txRAM[txRDPTR]
   logic        txHVLD;                         // txHEAD is up to date

   always_ff @(posedge clk)
     begin
        if (wbfWR & !regBSY & (regTDN | !txPTR[8]))
          txRAM[regTDN ? 8'd0 : txPTR[7:0]] <= chDATAI;
        txHEAD <= txRAM[txRDPTR];
     end

   //
   // txHEAD is read a clock after txRDPTR changes
   //

   always_ff @(posedge clk)
     begin
        if (rst)
          txHVLD <= 0;
        else
          txHVLD <= !(chTXPOP | xmtRD | clear);
     end

   //
   // Receive buffer
   //

   logic [15:0] rxRAM[0:255];                   // Receive buffer
   logic [ 7:0] rxWRPTR;                        // Next word from the console
   logic [ 7:0] rxPTR;                          // Next word for the KS10
   logic [ 8:0] rxCNT;                          // Words left for the KS10
   logic [15:0] rxHEAD;                         // rxRAM[rxPTR]

   always_ff @(posedge clk)
     begin
        if (chRXPUSH & !regRDN)
          rxRAM[rxWRPTR] <= chRXDATA;
        rxHEAD <= rxRAM[rxPTR];
     end

   //
   // State
   //

   always_ff @(posedge clk)
     begin
        if (clear)
          begin
             regLUP  <= 0;
             regSPY  <= 0;
             regREN  <= 0;
             regTEN  <= 0;
             regTDN  <= 1;
             regBSY  <= 0;
             regRDN  <= 0;
             regERR  <= 0;
             regLOST <= 0;
             txPTR   <= 0;
             txRDPTR <= 0;
             rxWRPTR <= 0;
             rxPTR   <= 0;
             rxCNT   <= 0;
          end
        else
          begin

             //
             // CSR writes.  The command bits are replaced by each write.
             //

             if (wrLO)
               begin
                  regLUP <= chDATAI[1];
                  regSPY <= chDATAI[2];
                  regREN <= chDATAI[4];
                  regTEN <= chDATAI[5];
               end

             //
             // Transmitter
             //  The first word after TDN restarts the buffer.  Words past
             //  the end of the buffer are dropped.  Nothing changes while
             //  the console has the buffer.
             //

             if (wbfWR & !regBSY)
               begin
                  if (regTDN)
                    begin
                       regTDN <= 0;
                       txPTR  <= 9'd1;
                    end
                  else if (!txPTR[8])
                    txPTR <= txPTR + 1'b1;
               end

             if (xmtRD & !regBSY)
               begin
                  regBSY  <= 1;
                  regTDN  <= 0;
                  txRDPTR <= 0;
               end

             if (chTXPOP)
               txRDPTR <= txRDPTR + 1'b1;

             if (chTXDONE & regBSY)
               begin
                  regBSY <= 0;
                  regTDN <= 1;
                  txPTR  <= 0;
               end

             if (cmdTCL)
               begin
                  regBSY <= 0;
                  regTDN <= 1;
                  txPTR  <= 0;
               end

             //
             // Receiver
             //

             if (chRXRESET)
               rxWRPTR <= 0;
             else if (chRXPUSH & !regRDN)
               rxWRPTR <= rxWRPTR + 1'b1;

             if (chRXCOMMIT & !regRDN)
               begin
                  regRDN  <= 1;
                  regERR  <= chRXERR;
                  rxPTR   <= 0;
                  rxCNT   <= {1'b0, rxWRPTR};
                  rxWRPTR <= 0;
               end

             if (rbfRD & (rxCNT != 0))
               begin
                  rxPTR <= rxPTR + 1'b1;
                  rxCNT <= rxCNT - 1'b1;
               end

             if (chLOSTINC & (regLOST != 4'hf))
               regLOST <= regLOST + 1'b1;

             if (cmdRCL)
               begin
                  regRDN  <= 0;
                  regERR  <= 0;
                  regLOST <= 0;
                  rxCNT   <= 0;
                  rxPTR   <= 0;
                  rxWRPTR <= 0;
               end

          end
     end

   //
   // Register contents
   //

   wire [15:0] regCSR = {regRDN, regERR, 1'b0, regLOST, 1'b0, regTDN, 1'b0,
                         regTEN, regREN, 1'b0, regSPY, regLUP, regBSY};

   wire [11:0] regRBC = (rxCNT == 0) ? 12'o7777 : {rxCNT[7:0] - 1'b1, 4'hf};

   //
   // Interrupt
   //

   wire chINT = (regRDN & regREN) | (regTDN & regTEN);

   assign unibus.devINTRO = chINT ? chINTR : 4'b0;

   //
   // Bus ACK.  Every register in the block answers.
   //

   assign unibus.devACKO = chREAD | chWRITE | (vectREAD & chINT);

   //
   // Bus Mux
   //

   always_comb
     begin
        unibus.devDATAO = 0;
        if (csrREAD)
          unibus.devDATAO = {20'b0, regCSR};
        if (mynREAD | xmtREAD)
          unibus.devDATAO = {20'b0, chNODE};
        if (rbfREAD)
          unibus.devDATAO = {20'b0, (rxCNT != 0) ? rxHEAD : 16'b0};
        if (rbcREAD)
          unibus.devDATAO = {20'b0, 4'b0, regRBC};
        if (vectREAD & chINT)
          unibus.devDATAO = {18'b0, chVECT};
     end

   //
   // Console interface
   //

   assign chTXRDY  = regBSY;
   assign chTXLEN  = txPTR;
   assign chTXDATA = txHEAD;
   assign chTXHVLD = txHVLD;
   assign chRXFREE = !regRDN;
   assign chLUP    = regLUP;
   assign chSPY    = regSPY;

   //
   // The CH11 is not a bus master
   //

   assign unibus.devACLO  = 0;
   assign unibus.devREQO  = 0;
   assign unibus.devADDRO = 0;

endmodule
