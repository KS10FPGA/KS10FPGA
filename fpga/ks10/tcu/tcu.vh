////////////////////////////////////////////////////////////////////
//
// KS-10 Processor
//
// Brief
//   TCU150 definitions
//
// Details
//   This file contains TCU150 configuration parameters
//
// File
//   tcu.vh
//
// Author
//   Rob Doyle - doyle (at) cox (dot) net
//
////////////////////////////////////////////////////////////////////
//
// Copyright (C) 2026 Rob Doyle
//
// This source file may be used and distributed without
// restriction provided that this copyright statement is not
// removed from the file and that any derivative work contains
// the original copyright notice and the associated disclaimer.
//
// This source file is free software; you can redistribute it
// and/or modify it under the terms of the GNU Lesser General
// Public License as published by the Free Software Foundation;
// version 2.1 of the License.
//
// This source is distributed in the hope that it will be
// useful, but WITHOUT ANY WARRANTY; without even the implied
// warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
// PURPOSE. See the GNU Lesser General Public License for more
// details.
//
// You should have received a copy of the GNU Lesser General
// Public License along with this source; if not, download it
// from http://www.gnu.org/licenses/lgpl.txt
//
////////////////////////////////////////////////////////////////////

`ifndef __TCU_VH
`define __TCU_VH

`include "../uba/uba.vh"

//
// TCU Parameters
//

`define tcuDEV        (`devUBA3)        // Device 3
`define tcuADDR       (18'o760770)      // Base Address

//
// Addresses
//

`define yymmddOFFSET  (3'd0)            // YMD Offset    (760770)
`define hhmmOFFSET    (3'd2)            // HM Offset     (760772)
`define ssOFFSET      (3'd4)            // S Offset      (760774)
`define stateOFFSET   (3'd6)            // State Offset  (760776)

//
// Bits in Status Register
//

`define tcuREADY(reg) (reg[ 7])         // TCU Ready
`define hmREADY(reg)  (reg[14])         // HM Ready
`define ymdREADY(reg) (reg[15])         // YMD Ready

`endif
