////////////////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   CH11 Chaosnet Interface definitions
//
// File
//   ch11.vh
//
////////////////////////////////////////////////////////////////////////////////
//
// This source file is part of the KS10 FPGA project and may be used and
// distributed under the terms of the GNU Lesser General Public License
// version 2.1, like the rest of the project.
//
////////////////////////////////////////////////////////////////////////////////

`ifndef __CH11_VH
`define __CH11_VH

`include "../uba/uba.vh"

//
// CH11 Parameters
//
//  These are the values that ITS expects (ch11.defs1, its.1652): the CH11
//  is on UBA3 at 764140 and interrupts at BR4 through vector 270.
//

`define ch1DEV        (`devUBA3)        // Device 3
`define ch1INTR       (`ubaINTR4)       // Interrupt 4
`define ch1VECT       (18'o000270)      // Interrupt Vector
`define ch1ADDR       (18'o764140)      // Base Address

//
// Register Address offsets
//

`define chCSROFFSET   (4'o00)           // CSR (RW)
`define chMYNOFFSET   (4'o02)           // MYN (R), WBF (W)
`define chRBFOFFSET   (4'o04)           // RBF (R)
`define chRBCOFFSET   (4'o06)           // RBC (R)
`define chXMTOFFSET   (4'o12)           // XMT (R)

`endif
