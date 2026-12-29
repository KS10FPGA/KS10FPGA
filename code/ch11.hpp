//******************************************************************************
//
//  KS10 Console Microcontroller
//
//! \brief
//!    CH11 Chaosnet Interface Bridge
//!
//! \details
//!    Connects the FPGA CH11 to a Chaosnet over UDP (CHUDP) peer, such as
//!    SIMH running ITS or a Chaosnet bridge.
//!
//! \file
//!    ch11.hpp
//!
//******************************************************************************
//
// This file is part of the KS10 FPGA project.
//
// This program is free software: you can redistribute it and/or modify it
// under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option)
// any later version.
//
// This software is distributed in the hope that it will be useful, but WITHOUT
// ANY WARRANTY; without even the implied warranty of MERCHANTABILITY or
// FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
// more details.
//
// You should have received a copy of the GNU General Public License along with
// this software.  If not, see <http://www.gnu.org/licenses/>.
//
//******************************************************************************

#ifndef __CH11_HPP
#define __CH11_HPP

#include <stdint.h>

//!
//! \brief
//!    CH11 Chaosnet Interface Bridge
//!

class ch11_t {
    public:
        static const uint32_t baseADDR = 03764140;      //!< CH11 base address (UBA3)

        static void setNode(uint16_t node);
        static uint16_t getNode(void);
        static bool attach(unsigned int lport, const char *rhost, unsigned int rport, bool trace);
        static void detach(void);
        static void setTrace(bool trace);
        static void status(void);
        static void dumpRegs(void);
};

#endif
