//******************************************************************************
//
//  KS10 Console Microcontroller
//
//! \brief
//!    Tape File simulator
//!
//! \details
//!    This file defines an object that performs tape operations on a tape file.
//!
//! \file
//!    tape.cpp
//!
//! \author
//!    Rob Doyle - doyle (at) cox (dot) net
//
//******************************************************************************
//
// Copyright (C) 2021-2022 Rob Doyle
//
// This file is part of the KS10 FPGA Project
//
// The KS10 FPGA project is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by the Free
// Software Foundation, either version 3 of the License, or (at your option) any
// later version.
//
// The KS10 FPGA project is distributed in the hope that it will be useful, but
// WITHOUT ANY WARRANTY; without even the implied warranty of MERCHANTABILITY
// or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU General Public License for
// more details.
//
// You should have received a copy of the GNU General Public License along with
// this software.  If not, see <http://www.gnu.org/licenses/>.
//
//******************************************************************************

#include <exception>

#include <stdio.h>
#include <time.h>
#include <unistd.h>

#include "mt.hpp"
#include "tape.hpp"
#include "dasm.hpp"
#include "ks10.hpp"
#include "vt100.hpp"
#include "commands.hpp"

#define DEBUG_TOP(...)          ({if (debug & debugTOP     ) printf(__VA_ARGS__);})
#define DEBUG_HEADER(...)       ({if (debug & debugHEADER  ) printf(__VA_ARGS__);})
#define DEBUG_UNLOAD(...)       ({if (debug & debugUNLOAD  ) printf(__VA_ARGS__);})
#define DEBUG_REWIND(...)       ({if (debug & debugREWIND  ) printf(__VA_ARGS__);})
#define DEBUG_PRESET(...)       ({if (debug & debugPRESET  ) printf(__VA_ARGS__);})
#define DEBUG_ERASE(...)        ({if (debug & debugERASE   ) printf(__VA_ARGS__);})
#define DEBUG_WRTM(...)         ({if (debug & debugWRTM    ) printf(__VA_ARGS__);})
#define DEBUG_RDFWD(...)        ({if (debug & debugRDFWD   ) printf(__VA_ARGS__);})
#define DEBUG_RDREV(...)        ({if (debug & debugRDREV   ) printf(__VA_ARGS__);})
#define DEBUG_WRCHKFWD(...)     ({if (debug & debugWRCHKFWD) printf(__VA_ARGS__);})
#define DEBUG_WRCHKREV(...)     ({if (debug & debugWRCHKREV) printf(__VA_ARGS__);})
#define DEBUG_WRFWD(...)        ({if (debug & debugWRFWD   ) printf(__VA_ARGS__);})
#define DEBUG_SPCFWD(...)       ({if (debug & debugSPCFWD  ) printf(__VA_ARGS__);})
#define DEBUG_SPCREV(...)       ({if (debug & debugSPCREV  ) printf(__VA_ARGS__);})
#define DEBUG_BOTEOT(...)       ({if (debug & debugBOTEOT  ) printf(__VA_ARGS__);})
#define DEBUG_DELAY(...)        ({if (debug & debugDELAY   ) printf(__VA_ARGS__);})
#define DEBUG_VALIDATE(...)     ({if (debug & debugVALIDATE) printf(__VA_ARGS__);})
#define DEBUG_DATA(...)         ({if (debug & debugDATA    ) printf(__VA_ARGS__);})
#define DEBUG_POS(...)          ({if (debug & debugPOS     ) printf(__VA_ARGS__);})

#define PARANOID
#undef  DEBUG_REGS

//!
//! \brief
//!    max() macro
//!
//! \note
//!    This uses GCC language extensions.
//!

#define max(a,b) ({           \
    __typeof__ (a) _a = (a);  \
    __typeof__ (b) _b = (b);  \
    _a > _b ? _a : _b;        \
})

//
// TU77 motion timing, in microseconds.  These are the times that DSTUA expects
// from a TU77.  The start-up (ACCL) time comes from the FPGA, not from here.
//

static const uint64_t     c_minWait   =    10;  // Minimum wait for the Word Counter
static const unsigned int c_readGap   =  3450;  // Inter-record gap after ACCL negates
static const unsigned int c_readStop  =   500;  // Last frame to SDWN on a read
static const unsigned int c_writeStop =  2200;  // Last frame to SDWN on a write
static const unsigned int c_eraseTime = 31500;  // Erase, less ACCL
static const unsigned int c_writeTM   = 32800;  // Write Tape Mark, less ACCL

//!
//! \brief
//!    Get a monotonic time
//!
//! \returns
//!    Time in microseconds
//!

static inline uint64_t nowUsec(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000000ULL + ts.tv_nsec / 1000;
}

//!
//! \brief
//!    Wait a delay proportional to number of bytes at the current recording
//!    density.
//!
//! \details
//!    The TU77 reads and writes at 125 inches-per-second (nominally).
//!
//!    With a recording density of 800 bytes-per-inch and with a read/write
//!    speed of 125 inches-per-second, data is transferred at 100,000
//!    bytes-per-second.
//!
//!    With a recording density of 1600 bytes-per-inch and with a read/write
//!    speed of 125 inches-per-second, data is transferred at 200,000
//!    bytes-per-second.
//!

inline void tape_t::waitReadWrite(uint8_t density, unsigned int bytes) {
    float microsec = (float)bytes * usecPerFrame(density);
    DEBUG_DELAY("TAPE: Unit %d: Read/write delay is %.1f ms.\n", unit, microsec * 0.001);
    usleep((unsigned int)microsec + 0.5);
}

//!
//! \brief
//!    Time taken for one frame to pass the tape head at the current recording
//!    density.
//!
//! \param [in] density -
//!    Recording density
//!
//! \returns
//!    Microseconds per frame
//!

inline float tape_t::usecPerFrame(uint8_t density) {
    return (density == d_1600BPI) ? 1.0e6/200000.0 : 1.0e6/100000.0;
}

//!
//! \brief
//!    Wait until a number of frames have passed the tape head.
//!
//! \details
//!    Tape data is transferred at the speed of the tape.  A word only lasts
//!    for 20 to 50 microseconds, and usleep() cannot wait for such a short
//!    time, so the last part of the wait spins on the clock.
//!
//!    The time is measured from the start of the record, so a transfer that
//!    gets delayed by the operating system catches up again.  It always waits
//!    for a minimum time because the caller is about to look at the Word
//!    Counter, and the NPR that updates the Word Counter has to finish first.
//!
//! \param [in] start -
//!    Time of the first frame in the record
//!
//! \param [in] frames -
//!    Number of frames that must have passed since the start of the record
//!
//! \param [in] density -
//!    Recording density
//!

inline void tape_t::waitFrames(uint64_t start, unsigned int frames, uint8_t density, bool minWait) {
    uint64_t now    = nowUsec();
    uint64_t target = start + (uint64_t)((float)frames * usecPerFrame(density));

    if (!minWait && (target <= now)) {
        return;
    }
    if (target < now + c_minWait) {
        target = now + c_minWait;
    }
    if (target - now > 200) {
        usleep((unsigned int)(target - now - 150));
    }
    while (nowUsec() < target) {
        ;
    }
}

//!
//! \brief
//!    Wait a delay proportional to file offset for rewind at the current
//!    recording density.
//!
//! \details
//!    The tape drive rewinds at 350 inches-per-second (nominally).
//!
//!    With a recording density of 800 bytes-per-inch and with a rewind speed
//!    of 350 inches-per-second, the tape rewinds at 280,000 bytes-per-second.
//!
//!    With a recording density of 1600 bytes-per-inch and with a rewind speed
//!    of 350 inches-per-second, the tape rewinds at 560,000 bytes-per-second.
//!

inline void tape_t::waitRewind(uint8_t density, unsigned int offset) {
    float usec_per_byte = (density == d_1600BPI) ? 1.0e6/560000.0 : 1.0e6/280000.0;
    float microsec = (float)offset * usec_per_byte;
    DEBUG_DELAY("TAPE: Unit %d: Rewind delay is %.1f ms.\n", unit, microsec * 0.001);
    usleep((unsigned int)microsec + 0.5);
}

//!
//! \brief
//!    Read header from tape file
//!
//! \details
//!    Header data is always little-endian.
//!
//!    If we can't read the entire header, we assume we are at EOT.
//!
//! \returns
//!    32-bit data header or error indication
//!

uint32_t tape_t::readHeader(void) {

    uint8_t buf[4];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    size_t nread = fread(buf, sizeof(buf[0]), bufsiz, fp);
    if (nread != bufsiz) {
        DEBUG_HEADER("TAPE: %sUnit %d: Error: readHeader(): fread() returned %d.%s\n", vt100fg_red, unit, nread, vt100at_rst);
        return h_EOT;
    }

    return ((((uint32_t) buf[0]) <<  0) |
            (((uint32_t) buf[1]) <<  8) |
            (((uint32_t) buf[2]) << 16) |
            (((uint32_t) buf[3]) << 24));
}

//!
//! \brief
//!    Write header to tape file
//!
//! \returns
//!    0 if header written sucessfully, -1 otherwise.
//!

int tape_t::writeHeader(uint32_t header) {

    char buf[4];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    buf[0] = ((header & 0x000000ff) >>  0);
    buf[1] = ((header & 0x0000ff00) >>  8);
    buf[2] = ((header & 0x00ff0000) >> 16);
    buf[3] = ((header & 0xff000000) >> 24);

    size_t nwrite = fwrite(buf, sizeof(buf[0]), bufsiz, fp);
    if (nwrite != bufsiz) {
        printf("TAPE: Unit %d: Error: writeHeader() - fwrite() returned %d.\n", unit, nwrite);
        return -1;
    }
    return 0;
}

//!
//! \brief
//!
//!    Read one word of PDP-10 CORDMP Data from tape
//!
//! \param [out] data
//!    36-bit data word which was read.
//!
//! \details
//!    Core Dump Data (Format 0) is stored as follows:
//!
//!    Byte 0: B00 B01 B02 B03 B04 B05 B06 B07
//!    Byte 1: B08 B09 B10 B11 B12 B13 B14 B15
//!    Byte 2: B16 B17 B18 B19 B20 B21 B22 B23
//!    Byte 3: B24 B25 B26 B27 B28 B29 B30 B31
//!    Byte 4:  0   0   0   0  B32 B33 B34 B35
//!
//! \returns
//!    0 if data is written successfully, -1 otherwise.
//!

inline int tape_t::readDataCORDMP(ks10_t::data_t &data) {

    uint8_t buf[5];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    size_t nread = fread(buf, sizeof(buf[0]), bufsiz, fp);
    if (nread != bufsiz) {
        printf("TAPE: Unit %d: Error: readData(CoreDump) - fread() returned %d.\n", unit, nread);
        return -1;
    }

    data = ((((ks10_t::data_t)buf[0] & 0xff) << 28) |
            (((ks10_t::data_t)buf[1] & 0xff) << 20) |
            (((ks10_t::data_t)buf[2] & 0xff) << 12) |
            (((ks10_t::data_t)buf[3] & 0xff) <<  4) |
            (((ks10_t::data_t)buf[4] & 0x0f) <<  0));

    return 0;
}

//!
//! \brief
//!    Read one word of PDP-10 COMPAT Data from tape
//!
//! \param [out] data
//!    36-bit data word which was read.
//!
//! \details
//!    Compat Data (Format 3) is stored as follows:
//!
//!    Byte 0: B00 B01 B02 B03 B04 B05 B06 B07
//!    Byte 1: B08 B09 B10 B11 B12 B13 B14 B15
//!    Byte 2: B16 B17 B18 B19 B20 B21 B22 B23
//!    Byte 3: B24 B25 B26 B27 B28 B29 B30 B31
//!
//! \returns
//!    0 if data is written successfully, -1 otherwise.
//!

inline int tape_t::readDataCOMPAT(ks10_t::data_t &data) {

    uint8_t buf[4];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    size_t nread = fread(buf, sizeof(buf[0]), bufsiz, fp);
    if (nread != bufsiz) {
        printf("TAPE: Unit %d: Error: readData(Compat) - fread() returned %d.\n", unit, nread);
        return -1;
    }

    data = ((((ks10_t::data_t)buf[0] & 0xff) << 28) |
            (((ks10_t::data_t)buf[1] & 0xff) << 20) |
            (((ks10_t::data_t)buf[2] & 0xff) << 12) |
            (((ks10_t::data_t)buf[3] & 0xff) <<  4));

    return 0;
}

//!
//! \brief
//!    Read one word of data from file.
//!
//! \details
//!    The data can be in diferent formats
//!
//! \param data
//!    36-bit data word to be written
//!
//! \param format
//!    Format to be written
//!
//! \returns
//!    0 if data is written successfully, -1 otherwise.
//!

int tape_t::readData(uint8_t format, ks10_t::data_t &data) {
    switch (format) {
        case f_CORDMP:
            return readDataCORDMP(data);
        case f_COMPAT:
            return readDataCOMPAT(data);
    }
    return -1;
}

//!
//! \brief
//!    Write one word of PDP-10 CORDMP Data to tape
//!
//! \param data
//!    36-bit data word to be written
//!
//! \details
//!    Core Dump Data (Format 0) is stored as follows:
//!
//!    Byte 0: B00 B01 B02 B03 B04 B05 B06 B07
//!    Byte 1: B08 B09 B10 B11 B12 B13 B14 B15
//!    Byte 2: B16 B17 B18 B19 B20 B21 B22 B23
//!    Byte 3: B24 B25 B26 B27 B28 B29 B30 B31
//!    Byte 4:  0   0   0   0  B32 B33 B34 B35
//!

int tape_t::writeDataCORDMP(ks10_t::data_t data) {

    char buf[5];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    buf[0] = ((data & 0xff0000000) >> 28);
    buf[1] = ((data & 0x00ff00000) >> 20);
    buf[2] = ((data & 0x0000ff000) >> 12);
    buf[3] = ((data & 0x000000ff0) >>  4);
    buf[4] = ((data & 0x00000000f) >>  0);

    size_t nwrite = fwrite(buf, sizeof(buf[0]), bufsiz, fp);
    if (nwrite != bufsiz) {
        printf("TAPE: Unit %d: Error: writeCoreDump() - fwrite() returned %d.\n", unit, nwrite);
        return -1;
    }

    return 0;
}

//!
//! \brief
//!    Write one word of PDP-10 COMPAT Data to tape
//!
//! \param data
//!    36-bit data word to be written
//!
//! \details
//!    Compat Data (Format 3) is stored as follows:
//!
//!    Byte 0: B00 B01 B02 B03 B04 B05 B06 B07
//!    Byte 1: B08 B09 B10 B11 B12 B13 B14 B15
//!    Byte 2: B16 B17 B18 B19 B20 B21 B22 B23
//!    Byte 3: B24 B25 B26 B27 B28 B29 B30 B31

int tape_t::writeDataCOMPAT(ks10_t::data_t data) {

    char buf[4];
    const unsigned int bufsiz = sizeof(buf)/sizeof(buf[0]);

    buf[0] = ((data & 0xff0000000) >> 28);
    buf[1] = ((data & 0x00ff00000) >> 20);
    buf[2] = ((data & 0x0000ff000) >> 12);
    buf[3] = ((data & 0x000000ff0) >>  4);

    size_t nwrite = fwrite(buf, sizeof(buf[0]), bufsiz, fp);
    if (nwrite != bufsiz) {
        printf("TAPE: Unit %d: Error: writeCoreDump() - fwrite() returned %d.\n", unit, nwrite);
        return -1;
    }
    return 0;
}

//!
//! \brief
//!    Read one word of data from file.
//!
//! \details
//!    The data can be in diferent formats
//!
//! \param data
//!    36-bit data word to be written
//!
//! \param format
//!    Format to be written
//!
//! \returns
//!    36-bit data word
//!

int tape_t::writeData(ks10_t::data_t data, uint8_t format) {
    switch (format) {
        case f_CORDMP:
            return writeDataCORDMP(data);
        case f_COMPAT:
            return writeDataCOMPAT(data);
    }
    return -1;
}

//!
//! \brief
//!    This function peforms a tape unload function
//!
//! \details
//!    This function does the following:
//!
//!    #.  It performs a delay that is proportional to the initial file position.
//!    #.  Sets the file position back to the beginning-of-file.
//!

void tape_t::unload(uint64_t mtDIR) {
    DEBUG_UNLOAD("TAPE: Unit %d: Unload.\n", unit);
    objcnt = 1;
    reccnt = 1;
    filcnt = 1;
    waitRewind(getDEN(mtDIR), ftell(fp));
    fseek(fp, 0, SEEK_SET);
    DEBUG_UNLOAD("TAPE: Unit %d: Unload Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This function peforms a tape rewind function
//!
//! \details
//!    This function does the following:
//!
//!    #.  It performs a delay that is proportional to the initial file position.
//!    #.  Sets the file position back to the beginning-of-file.
//!

void tape_t::rewind(uint64_t mtDIR) {
    DEBUG_REWIND("TAPE: Unit %d: Rewind.\n", unit);
    objcnt = 1;
    reccnt = 1;
    filcnt = 1;
    waitRewind(getDEN(mtDIR), ftell(fp));
    fseek(fp, 0, SEEK_SET);
    DEBUG_REWIND("TAPE: Unit %d: Rewind Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This function peforms a tape read-in preset function
//!
//! \details
//!    This function does the following:
//!
//!    #.  It performs a delay that is proportional to the initial file position.
//!    #.  Sets the file position back to the beginning-of-file.
//!

void tape_t::preset(uint64_t mtDIR) {
    DEBUG_PRESET("TAPE: Unit %d: Preset.\n", unit);
    objcnt = 1;
    reccnt = 1;
    filcnt = 1;
    waitRewind(getDEN(mtDIR), ftell(fp));
    fseek(fp, 0, SEEK_SET);
    DEBUG_PRESET("TAPE: Unit %d: Preset Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This function erases approximately 3 inches of tape.
//!
//! \details
//!    Starting at the current position, erase the amount of tape indicated by
//!    the specified length and density. If the end of the gap overwrites an
//!    existing record, shorten that record appropriately. Position the tape
//!    after the gap.
//!
//!    The TU-45 supports densities of either 800 Bytes-Per-Inch (BPI) or 1600
//!    Bytes-Per-Inch (BPI); therefore this command erases either 2400 bytes or
//!    4800 bytes of data.
//!
//!    The TU-45 also operates at 75 inches per second. Therefore the tape
//!    motion requires 40 milliseconds to erase 3 inches of tape.
//!
//! \note
//!    Because headers are 4 bytes, and PDP10 words are either 4 bytes or 5 bytes,
//!    the erase gap should always be a multiple of 20 bytes.
//!

void tape_t::erase(uint64_t mtDIR) {
    DEBUG_ERASE("TAPE: Unit %d: Erase.\n", unit);

    size_t bytes = (getDEN(mtDIR) == d_1600BPI) ? 3 * 1600 : 3 * 800;
    int gaps = bytes / sizeof(h_GAP);

    //
    // Look at what is on the tape, then go back so the gap starts at the
    // current position.
    //

    long pos = ftell(fp);
    uint32_t header = readHeader();
    DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, header, header, pos);
    fseek(fp, pos, SEEK_SET);

    //
    // Only a record that is longer than the gap can be shortened. Anything
    // else (a short record, a tape mark, a gap, the end of the tape, or old
    // data left after a shorter record was written over a longer one) is
    // just overwritten.
    //

    if (((header & 0xffff0000) == 0) && (header > bytes)) {

        long remain = (long)header - (long)bytes;

        DEBUG_ERASE("TAPE: Unit %d: Header was valid. Writing GAP and updating the following record.\n", unit);
        for (int i = 0; i < gaps; i++) {
            writeHeader(h_GAP);
        }

        DEBUG_ERASE("TAPE: Unit %d: Header - bytes was %ld.\n", unit, remain);

        writeHeader(remain);
        fseek(fp, padded(remain), SEEK_CUR);
        writeHeader(remain);
        fseek(fp, -(padded(remain) + 2 * (long)sizeof(header)), SEEK_CUR);

    } else {

        DEBUG_ERASE("TAPE: Unit %d: Header was not valid. Just writing GAP.\n", unit);
        for (int i = 0; i < gaps; i++) {
            writeHeader(h_GAP);
        }

        //
        // This erase can potentially make the file larger.
        //

        fsize = max(fsize, ftell(fp));
    }

    usleep(c_eraseTime);

    DEBUG_ERASE("TAPE: Unit %d: Erase Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This function peforms a write tape mark function
//!
//! \details
//!    Write a tape mark at the current position. Position the tape after the
//!    new tape mark.
//!

void tape_t::writeTapeMark(uint64_t /*mtDIR*/) {
    DEBUG_WRTM("TAPE: Unit %d: Write Tape Mark.\n", unit);
    writeHeader(h_TM);
    ks10_t::writeMTDIR(ks10_t::mtDIR_SETTM);
    fsize = max(fsize, ftell(fp));
    usleep(c_writeTM);
    DEBUG_WRTM("TAPE: Unit %d: Write Tape Mark Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This peforms a space forward function
//!
//! \details
//!    The Space Forward command moves the tape forward (toward EOT) on the
//!    selected transport over the number of records specified by the Frame
//!    Count register. Each time a new record is detected, the Frame Counter
//!    is incremented. The Space Forward function terminates when any of
//!    the following condtions exist:
//!
//!    - A Tape Mark (TM) is detected. In that case, assert Tape Mark
//!      (MTDS[TM] = 1) and position the file just after the tape mark, or
//!    - An end-of-file is detected. In that case, assert End-of-Tape
//!     (MTDS[EOT] = 1) and position the file at the end-of-file, or
//!    - The contents of the Frame Counter register is incremented to zero.
//!
//!    When a TM or EOT is detected, the contents of the Frame Count Register
//!    indicates the number of records that were spaced over.
//!
//!    When completed, the Space Forward function:
//!
//!    - Asserts Attention Active (MTDS[ATA] = 1), and
//!    - Asserts Drive Ready (MTDS[DRY] = 1).
//!

void tape_t::spaceForward(uint64_t /*mtDIR*/) {

    DEBUG_SPCFWD("TAPE: Unit %d: Space Forward.\n", unit);
    bool done = false;

    do {

        uint32_t header = readHeader();
        DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, header, header, ftell(fp) - sizeof(header));

        if (header == h_GAP) {
            continue;
        } else if (header == h_EOT) {
            DEBUG_SPCFWD("TAPE: Unit %d: Physical EOT. Signal EOT.\n", unit);
            physEOT = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if (header == h_ERR) {
            DEBUG_SPCFWD("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header >= 0xff000000) && (header <= 0xffff0000)) {
            DEBUG_SPCFWD("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header == h_TM) && !lastTM) {
            DEBUG_SPCFWD("TAPE: Unit %d: Found Tape Mark. Signal Tape Mark.\n", unit);
            DEBUG_SPCFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, End of tape file %d.\n", unit, objcnt, ftell(fp), filcnt);
            filcnt += 1;
            objcnt += 1;
            reccnt = 1;
            lastTM = 1;
            done = true;
        } else if ((header == h_TM) && lastTM) {
            DEBUG_SPCFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, Logical EOT.\n", unit, objcnt, ftell(fp));
            lastTM = 1;
            done = true;
        } else {

            if (lastTM) {
                DEBUG_SPCFWD("TAPE: Unit %d: Processing tape file %d.\n", unit, filcnt);
            }

            unsigned int length = header & 0xffff;

            DEBUG_SPCFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, rec=%2d, len=%d.\n", unit, objcnt, ftell(fp), reccnt, length);

            //
            // Increment the Frame Counter
            //

            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
            objcnt += 1;
            reccnt += 1;

            //
            // Skip forward over the record data (and the pad byte of an odd
            // length record) and the header that follows the data.
            // This should not fail at EOF.  We've already validated the tape file.
            //
            // Note: fseek() doesn't fail if you seek past end-of-file.
            //

#ifdef PARANOID
            if (ftell(fp) + padded(length) + (long)sizeof(header) > fsize) {
                DEBUG_SPCFWD("TAPE: Unit %d: Space Forward. Would space forward past EOT.\n", unit);
                done = true;
                break;
            } else {
                fseek(fp, padded(length) + (long)sizeof(header), SEEK_CUR);
            }
#else
            fseek(fp, padded(length) + (long)sizeof(header), SEEK_CUR);
#endif

            //
            // Simulate delay from tape motion
            //

            uint64_t mtDIR  = ks10_t::readMTDIR();
            waitReadWrite(getDEN(mtDIR), length);

            //
            // Done when frame count is incremented to zero.  The drive also stops
            // after one record when EOT is up.  The frame count is left non-zero
            // and the RTL sets FCE.  See DSTUA TST167.
            //

            if (isFCZ(mtDIR) || (ftell(fp) > bytes_per_tape(getDEN(mtDIR)))) {
                DEBUG_SPCFWD("TAPE: Unit %d: Space Forward. Frame Count incremented to zero.\n", unit);
                done = true;
            }
        }

        if (header == h_TM) {
            usleep(c_readGap + c_readStop);            // Tape motion over the tape mark
            lastTM = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);   // A tape mark counts as a record
            ks10_t::writeMTDIR(ks10_t::mtDIR_SETTM);
        } else {
            lastTM = false;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);
        }

    } while (!done);

    DEBUG_SPCFWD("TAPE: Unit %d: Space Forward Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This peforms a space reverse function
//!
//! \details

void tape_t::spaceReverse(uint64_t /*mtDIR*/) {

    DEBUG_SPCREV("TAPE: Unit %d: Space Reverse.\n", unit);
    bool done = false;

    do {

        //
        // Check for BOT
        //

        if (ftell(fp) < 4) {
            DEBUG_SPCREV("TAPE: Unit %d: Space Reverse. Backspaced from BOT.\n", unit);
            break;
        }

        //
        // Seek to previous header
        //

        uint32_t header;
        fseek(fp, -sizeof(header), SEEK_CUR);
        header = readHeader();
        DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, header, header, ftell(fp) - sizeof(header));
        fseek(fp, -sizeof(header), SEEK_CUR);

        if (header == h_GAP) {
            continue;
        } else if (header == h_EOT) {
            DEBUG_SPCREV("TAPE: Unit %d: Physical EOT. Signal EOT.\n", unit);
            physEOT = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if (header == h_ERR) {
            DEBUG_SPCREV("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header >= 0xff000000) && (header <= 0xffff0000)) {
            DEBUG_SPCREV("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header == h_TM) && !lastTM) {
            DEBUG_SPCREV("TAPE: Unit %d: Found Tape Mark. Signal Tape Mark.\n", unit);
            DEBUG_SPCREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, End of tape file %d.\n", unit, objcnt, ftell(fp), filcnt);
            filcnt -= 1;
            objcnt -= 1;
            reccnt = -1;
            lastTM = 1;
            done = true;
        } else if ((header == h_TM) && lastTM) {
            DEBUG_SPCREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, Logical EOT.\n", unit, objcnt, ftell(fp));
            lastTM = 1;
            done = true;
        } else {

            if (lastTM) {
                DEBUG_SPCREV("TAPE: Unit %d: Processing tape file %d.\n", unit, filcnt);
            }

            unsigned int length = header & 0xffff;
            DEBUG_SPCREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, rec=%2d, len=%d.\n", unit, objcnt, ftell(fp), reccnt, length);
            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
            objcnt -= 1;
            reccnt -= 1;

            //
            // Skip reverse over the record data (and the pad byte of an odd
            // length record) and the header that preceeds the data.
            // This should not fail at BOF. We've already validated the tape file.
            //

#ifdef PARANOID
            if (ftell(fp) - padded(length) - (long)sizeof(header) < 0) {
                DEBUG_SPCREV("TAPE: Unit %d: Space Reverse. Would space backward past BOT.\n", unit);
                done = true;
                break;
            } else {
                fseek(fp, -(padded(length) + (long)sizeof(header)), SEEK_CUR);
            }
#else
            fseek(fp, -(padded(length) + (long)sizeof(header)), SEEK_CUR);
#endif

            //
            // Simulate delay from tape motion
            //

            uint64_t mtDIR = ks10_t::readMTDIR();
            waitReadWrite(getDEN(mtDIR), length);

            //
            // Done when frame count is incremented to zero.  The drive also stops
            // after one record when EOT is up.  The frame count is left non-zero
            // and the RTL sets FCE.  See DSTUA TST167.
            //

            if (isFCZ(mtDIR) || (ftell(fp) > bytes_per_tape(getDEN(mtDIR)))) {
                DEBUG_SPCREV("TAPE: Unit %d: Space Reverse. Frame Count incremented to zero.\n", unit);
                done = true;
            }
        }

        if (header == h_TM) {
            usleep(c_readGap + c_readStop);            // Tape motion over the tape mark
            lastTM = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);   // A tape mark counts as a record
            ks10_t::writeMTDIR(ks10_t::mtDIR_SETTM);
        } else {
            lastTM = false;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);
        }

    } while (!done);

    DEBUG_SPCREV("TAPE: Unit %d: Space Reverse Done. Pos = %ld.\n", unit, ftell(fp));
}

//!
//! \brief
//!    This peforms a write check forward function
//!

void tape_t::writeCheckForward(uint64_t mtDIR) {
    DEBUG_WRCHKFWD("TAPE: Unit %d: Write Check Forward.\n", unit);
    readForward(mtDIR);
    DEBUG_WRCHKFWD("TAPE: Unit %d: Write Check Forward Done.\n", unit);
}

//!
//! \brief
//!    This peforms write check reverse function
//!

void tape_t::writeCheckReverse(uint64_t mtDIR) {
    DEBUG_WRCHKREV("TAPE: Unit %d: Write Check Reverse.\n", unit);
    readReverse(mtDIR);
    DEBUG_WRCHKREV("TAPE: Unit %d: Write Check Reverse Done.\n", unit);
}

//!
//! \brief
//!    This peforms a write forward function
//!
//! \details
//!    Starting at the current position, write the initial record length,
//!    followed the data record, followed by the trailing record length.
//!    Position the tape after the trailing record length.
//!

void tape_t::writeForward(uint64_t mtDIR) {

    DEBUG_WRFWD("TAPE: Unit %d: Write Forward.\n", unit);
    int length = 0;
    uint8_t density = getDEN(mtDIR);
    uint8_t format = getFMT(mtDIR);
    int bpw = bytes_per_word(format);

    //
    // Save the location of the start header and write a fake header. We will
    // update the initial header later when we know the record size
    //

    long headPos = ftell(fp);
    writeHeader(0);

    uint64_t start = 0;
    uint64_t lastWord = 0;
    bool aborted = false;

    for (;;) {

        //
        // Check to see if there is any data to get from the Tape Controller.
        //

        uint64_t mtDIR = ks10_t::readMTDIR();

        if (isSTB(mtDIR)) {

            //
            // Check the Frame Counter and Word Counter. If the either is zero,
            // we are done.  The FPGA holds them while STB is asserted, so the
            // read above has them.
            //

            if (isFCZ(mtDIR) || isWCZ(mtDIR)) {
                DEBUG_WRFWD("TAPE: Unit %d: Write Forward. %s Count is zero.\n", unit, isWCZ(mtDIR) ? "Word" : "Frame");
                break;
            }

            //
            // Increment the Frame Counter
            //
            // Wait for a short time for the Frame Count and Word Counter to
            // increment in the Tape Controller.
            //
            // In CORDMP mode, the Frame Counter is incremented 5 times.
            // In COMPAT mode, the Frame Counter is incremented 4 times.
            //

            if (length == 0) {
                start = nowUsec();
            }

            //
            // The FPGA increments the Frame Counter once per frame
            // (mtDIR[INCFCW]).  At 1600 BPI a word lasts only 25 us.
            //

            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFCW | ks10_t::mtDIR_STB);
            length += bpw;

            //
            // Read the data from the tape controller
            // Negate STB after data is read
            //

            uint64_t data = getDATA(mtDIR);
            writeData(data, getFMT(mtDIR));
//          printf("Unit %d: %06o %06o: pos=%ld\n", unit, ks10_t::lh(data), ks10_t::rh(data), ftell(fp)-bpw);

            //
            // The next word is released at the speed of the tape.  Nothing
            // has to finish before the next word, so there is no minimum wait.
            //

            waitFrames(start, length, density, false);
            ks10_t::writeMTDIR(0);
            lastWord = nowUsec();

        } else if (isREADY(mtDIR)) {

            //
            // The FPGA asserts READY by itself when a Massbus Init or a Drive
            // Clear aborts the operation.  No more data will arrive for this
            // record.  Any data that arrives later belongs to the next command.
            //

            DEBUG_WRFWD("TAPE: Unit %d: Write Forward aborted after %d bytes.\n", unit, length);
            aborted = true;
            break;

        } else if (nowUsec() - lastWord > 1000) {

            //
            // The tape has not started yet
            //

            usleep(100);

        }

        //
        // Otherwise the NPR for the next word is in progress.  It will finish
        // in a few microseconds, which is much shorter than a usleep().
        //
    }

    //
    // An aborted write that transferred nothing leaves no record on the tape.
    //

    if (aborted && (length == 0)) {
        fseek(fp, headPos, SEEK_SET);
        return;
    }

    //
    // Update status
    //

    objcnt += 1;
    reccnt += 1;

    //
    // Pad an odd length record to an even number of bytes if this tape file
    // uses the SIMH layout.
    //

    if (padOdd && (length & 1)) {
        fputc(0, fp);
    }

    //
    // Write the end header and save the footer position. Update file size
    //

    writeHeader(length);
    DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, length, length, ftell(fp) - sizeof(length));

    long footPos = ftell(fp);
    fsize = max(fsize, footPos);

    //
    // Seek back to the header position, update the header, and seek back to
    // position after the footer.
    //

    fseek(fp, headPos, SEEK_SET);
    writeHeader(length);
    DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, length, length, ftell(fp) - sizeof(length));

    fseek(fp, footPos, SEEK_SET);

    //
    // The tape stops a fixed time after the last word.  The file update above
    // is done inside that time, so a slow file update does not lengthen it.
    // Sleep until shortly before the deadline, then spin for accuracy.
    //

    if (!aborted) {
        uint64_t deadline = lastWord + c_writeStop;
        uint64_t now = nowUsec();
        if (now + 150 < deadline) {
            usleep(deadline - now - 150);
        }
        while (nowUsec() < deadline) {
            ;
        }
    }

    DEBUG_WRFWD("TAPE: Unit %d: Write Forward Done. Pos = %ld. Length = %d\n", unit, ftell(fp), length);
}

//!
//! \brief
//!    This performs a read forward function
//!
//! \details
//!    At the start of the Read Forward operation, the contents of the Frame
//!    Count Register is set to zero.
//!
//!    The Read Forward operation reads data from the Tape File and transfers
//!    the data to memory while moving the tape in the forward direction
//!    (towards EOT). The status registers are updated during the operation as
//!    follows:
//!
//!    - The Frame Counter is incremented for every byte read from tape.
//!    - The Word Counter is incremented by two for every word read.
//!    - The Base Address is incremented by two for every word read.
//!
//!    Note: the number of bytes per word varies depending on the selected tape
//!    format and is usually either 4 bytes-per-word of 5 bytes-per-word.
//!
//!    The Read Forward operation terminates when any of the following conditions
//!    exist:
//!
//!    - A Tape Mark is detected. In that case, assert Tape Mark (MTDS[TM] = 1)
//!      and position the file just after the tape mark, or
//!    - An end-of-file is detected. In that case, assert End-of-Tape
//!      (MTDS[EOT] = 1) and position the file at the end-of-file, or
//!    - The Frame Count Register (MTFC) increments to zero.
//!    - The Word Count Register (MTWC) increments to zero.
//!
//!    When completed, the Read Forward function asserts Drive Ready (MTDS[DRY] = 1).
//!

void tape_t::readForward(uint64_t mtDIR) {

    DEBUG_RDFWD("TAPE: Unit %d: Read Forward.\n", unit);

    bool done = false;
    unsigned int total = 0;
    uint8_t density = getDEN(mtDIR);
    uint8_t format = getFMT(mtDIR);
    int bpw = bytes_per_word(format);

    do {

        uint32_t header  = readHeader();
        DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, header, header, ftell(fp) - sizeof(header));

        if (header == h_GAP) {
            continue;
        } else if (header == h_EOT) {
            DEBUG_RDFWD("TAPE: Unit %d: Physical EOT. Signal EOT.\n", unit);
            physEOT = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if (header == h_ERR) {
            DEBUG_RDFWD("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header >= 0xff000000) && (header <= 0xffff0000)) {
            DEBUG_RDFWD("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header == h_TM) && !lastTM) {
            DEBUG_RDFWD("TAPE: Unit %d: Found Tape Mark. Signal Tape Mark.\n", unit);
            DEBUG_RDFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, End of tape file %d.\n", unit, objcnt, ftell(fp), filcnt);
            filcnt += 1;
            objcnt += 1;
            reccnt += 1;
            done = true;
        } else if ((header == h_TM) && lastTM) {
            DEBUG_RDFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, Logical EOT.\n", unit, objcnt, ftell(fp));
            done = true;
        } else {
            if (lastTM) {
                DEBUG_RDFWD("TAPE: Unit %d: Processing tape file %d.\n", unit, filcnt);
            }

            unsigned int length = header & 0xffff;

            //
            // Read data from file then strobe it into the tape controller.
            // The strobe will increment the MTBA and MTWC registers.
            //
            // In CORDMP mode, the frame counter is incremented 5 times.
            // In COMPAT mode, the frame counter is incremented 4 times.
            //

            DEBUG_RDFWD("TAPE: Unit %d: obj=%3d, fpos=%7ld, rec=%2d, len=%d (%d words).\n", unit, objcnt, ftell(fp), reccnt, length, length / bpw);
            objcnt += 1;
            reccnt += 1;

            //
            // Start of the record data in the tape file
            //

            long dataPos = ftell(fp);

            //
            // Cross the inter-record gap.
            //

            usleep(c_readGap);

            bool aborted = false;
            unsigned int frames = 0;
            uint64_t start = nowUsec();

            for (unsigned int i = 0; i < length; i += bpw) {

                //
                // Read data from file.
                // This should not fail at EOF. We've already validated the tape file.
                //

                ks10_t::data_t data;
                int status = readData(format, data);
                if (status < 0) {
                    DEBUG_RDFWD("TAPE: Unit %d: Read Forward. Found EOF reading data.\n", unit);
                    done = true;
                    break;
                }

                //
                // Write data to Tape Controller
                //

                ks10_t::writeMTDIR(ks10_t::mtDIR_STB | data);
//              DEBUG_DATA("TAPE: Unit %d: %s pos=%ld\n", unit, dasm(data), ftell(fp));
                DEBUG_DATA("TAPE: Unit %d: %06o %06o: pos=%ld\n", unit, ks10_t::lh(data), ks10_t::rh(data), ftell(fp));

                //
                // Increment the Frame Counter
                //

                for (int j = 0; j < bpw; j++) {
                    ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
                }
                total  += 1;
                frames += bpw;

                //
                // Wait for this word to pass the tape head. That also gives
                // the Frame Count and Word Counter time to increment.
                //
                // The FPGA asserts READY by itself when a Massbus Init or a
                // Drive Clear aborts the operation.
                //

                waitFrames(start, frames, density);

                uint64_t mtDIR = ks10_t::readMTDIR();
                long remain = (long)length - (long)frames;
                if (isREADY(mtDIR)) {
                    DEBUG_RDFWD("TAPE: Unit %d: Read Forward aborted.\n", unit);
                    if (remain > 0) {
                        fseek(fp, remain, SEEK_CUR);
                    }
                    aborted = true;
                    done = true;
                    break;
                } else if (isWCZ(mtDIR)) {
                    DEBUG_WRFWD("TAPE: Unit %d: Read Forward. Word Count is zero.\n", unit);

                    //
                    // The transfer has finished, but the tape keeps going until
                    // the end of the record. The Frame Counter counts every
                    // frame in the record.
                    //

                    if (remain > 0) {
                        waitFrames(start, length, density);
                        for (long j = 0; j < remain; j++) {
                            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
                        }
                        fseek(fp, remain, SEEK_CUR);
                    }
                    done = true;
                    break;
                }
            }

            //
            // Skip over any data that was not transferred, the pad byte of an
            // odd length record, and the post-record header.
            // This should not fail at EOF. We've already validated the tape file.
            //

            fseek(fp, dataPos + padded(length), SEEK_SET);
            readHeader();

            //
            // Wait for the tape to pass the end of the record
            //

            if (!aborted) {
                usleep(c_readStop);
            }

            //
            // The drive stops in the gap after a record, even if the Word
            // Count is not zero.  The Frame Counter gives the record length.
            //

            done = true;
        }

        if (header == h_TM) {
            usleep(c_readGap + c_readStop);            // Tape motion over the tape mark
            lastTM = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_SETTM);
        } else {
            lastTM = false;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);
        }

    } while (!done);

    DEBUG_RDFWD("TAPE: Unit %d: Read Forward Done. Read %d words.\n", unit, total);
}

//!
//! \brief
//!    At the start of the Read Reverse operation, the contents of the Frame
//!    Count Register is set to zero.
//!
//!    The Read Reverse operation reads data from the Tape File and transfers
//!    the data to memory while moving the tape in the reverse direction
//!    (towards BOT). The status registers are updated during the operation as
//!    follows:
//!
//!    - The Frame Counter is incremented for every byte read from tape.
//!    - The Word Counter is incremented by two for every word read.
//!    - The Base Address is decremented by two for every word read.
//!
//!    Note: the number of bytes per word varies depending on the selected tape
//!    format and is usually either 4 bytes-per-word of 5 bytes-per-word.
//!
//!    The Read Reverse operation terminates when any of the following conditions
//!    exist:
//!
//!    - A Tape Mark is detected. In that case, assert Tape Mark (MTDS[TM] = 1)
//!      and position the file just after the tape mark, or
//!    - An beginning-of-file is detected. In that case, assert Beginning-of-Tape
//!      (MTDS[BOT] = 1) and position the file at the end-of-file, or
//!    - The Frame Count Register (MTFC) increments to zero.
//!    - The Word Count Register (MTWC) increments to zero.
//!
//!    When completed, the Read Forward function asserts Drive Ready (MTDS[DRY] = 1).
//!

void tape_t::readReverse(uint64_t mtDIR) {

    DEBUG_RDREV("TAPE: Unit %d: Read Reverse.\n", unit);

    bool done = false;
    unsigned int total = 0;
    uint8_t density = getDEN(mtDIR);
    uint8_t format  = getFMT(mtDIR);
    int bpw = bytes_per_word(format);

    do {

        if (ftell(fp) < 4) {
            DEBUG_RDREV("TAPE: Unit %d: Read Reverse. Backspaced from BOT.\n", unit);
            break;
        }

        uint32_t header;
        fseek(fp, -sizeof(header), SEEK_CUR);
        header = readHeader();
        DEBUG_HEADER("TAPE: Unit %d: Header was %d (0x%08x), (pos=%ld)\n", unit, header, header, ftell(fp) - sizeof(header));
        fseek(fp, -sizeof(header), SEEK_CUR);

        if (header == h_GAP) {
            continue;
        } else if (header == h_EOT) {
            DEBUG_RDREV("TAPE: Unit %d: Physical EOT. Signal EOT.\n", unit);
            physEOT = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if (header == h_ERR) {
            DEBUG_RDREV("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header >= 0xff000000) && (header <= 0xffff0000)) {
            DEBUG_RDREV("TAPE: Unit %d: Header Error.\n", unit);
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);    // Stopped without reading a tape mark
            break;
        } else if ((header == h_TM) && !lastTM) {
            DEBUG_RDREV("TAPE: Unit %d: Found Tape Mark. Signal Tape Mark.\n", unit);
            DEBUG_RDREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, End of tape file %d.\n", unit, objcnt, ftell(fp), filcnt);
            filcnt -= 1;
            objcnt -= 1;
            reccnt = -1;
            done = true;
        } else if ((header == h_TM) && lastTM) {
            DEBUG_RDREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, Logical EOT.\n", unit, objcnt, ftell(fp));
            done = true;
        } else {
            if (lastTM) {
                DEBUG_RDREV("TAPE: Unit %d: Processing tape file %d.\n", unit, filcnt);
            }

            unsigned int length = header & 0xffff;

            //
            // Read data from file then strobe it into the tape controller.
            // The strobe will increment the MTBA and MTWC registers. Wait
            // a microsecond for the before checking Word Count Zero (WCZ).
            // If WCZ is asserted, we are done.
            //
            // In CORDMP mode, the frame counter is incremented 5 times.
            // In COMPAT mode, the frame counter is incremented 4 times.
            //

            DEBUG_RDREV("TAPE: Unit %d: obj=%3d, fpos=%7ld, rec=%2d, len=%d (%d words).\n", unit, objcnt, ftell(fp), reccnt, length, length / bpw);
            objcnt -= 1;
            reccnt -= 1;

            //
            // Start of the record data in the tape file.  The data of an odd
            // length record is followed by a pad byte, which is skipped.
            //

            long dataPos = ftell(fp) - padded(length);
            fseek(fp, dataPos + length, SEEK_SET);

            //
            // Cross the inter-record gap.
            //

            usleep(c_readGap);

            bool aborted = false;
            unsigned int frames = 0;
            uint64_t start = nowUsec();

            for (unsigned int i = 0; i < length; i += bpw) {

                //
                // Check for beginning of file
                //

                if (ftell(fp) < 4) {
                    DEBUG_RDREV("TAPE: Unit %d: Read Reverse. Backspaced from BOT reading data.\n", unit);
                    break;
                }

                //
                // Read a word of data from the Tape File
                //

                fseek(fp, -bpw, SEEK_CUR);
                ks10_t::data_t data;
                readData(format, data);
                fseek(fp, -bpw, SEEK_CUR);
//              DEBUG_DATA("TAPE: Unit %d: %s pos=%ld\n", unit, dasm(data), ftell(fp));
                DEBUG_DATA("TAPE: Unit %d: %06o %06o: pos=%ld\n", unit, ks10_t::lh(data), ks10_t::rh(data), ftell(fp));

                //
                // Write data to Tape Controller
                //

                ks10_t::writeMTDIR(ks10_t::mtDIR_STB | data);
                DEBUG_DATA("TAPE: Unit %d: %s pos=%ld\n", unit, dasm(data), ftell(fp));

                //
                // Increment the Frame Counter
                //

                for (int j = 0; j < bpw; j++) {
                    ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
                }
                total  += 1;
                frames += bpw;

                //
                // Wait for this word to pass the tape head. That also gives
                // the Frame Count and Word Counter time to increment.
                //
                // The FPGA asserts READY by itself when a Massbus Init or a
                // Drive Clear aborts the operation.
                //

                waitFrames(start, frames, density);

                uint64_t mtDIR = ks10_t::readMTDIR();
                long remain = (long)length - (long)frames;
                if (isREADY(mtDIR)) {
                    DEBUG_RDREV("TAPE: Unit %d: Read Reverse aborted.\n", unit);
                    if (remain > 0) {
                        fseek(fp, -remain, SEEK_CUR);
                    }
                    aborted = true;
                    done = true;
                    break;
                } else if (isWCZ(mtDIR)) {
                    DEBUG_RDREV("TAPE: Unit %d: Read Reverse. Word Count is zero.\n", unit);

                    //
                    // The transfer has finished, but the tape keeps going until
                    // the start of the record. The Frame Counter counts every
                    // frame in the record.
                    //

                    if (remain > 0) {
                        waitFrames(start, length, density);
                        for (long j = 0; j < remain; j++) {
                            ks10_t::writeMTDIR(ks10_t::mtDIR_INCFC);
                        }
                        fseek(fp, -remain, SEEK_CUR);
                    }
                    done = true;
                    break;
                }
            }

            //
            // Skip over any data that was not transferred and the header that
            // precedes the record.
            // This should not fail at BOF. We've already validated the tape file.
            //

            fseek(fp, dataPos - (long)sizeof(header), SEEK_SET);

            //
            // Wait for the tape to pass the start of the record
            //

            if (!aborted) {
                usleep(c_readStop);
            }

            //
            // The drive stops in the gap after a record, even if the Word
            // Count is not zero.  The Frame Counter gives the record length.
            //

            done = true;
        }

        if (header == h_TM) {
            usleep(c_readGap + c_readStop);            // Tape motion over the tape mark
            lastTM = true;
            ks10_t::writeMTDIR(ks10_t::mtDIR_SETTM);
        } else {
            lastTM = false;
            ks10_t::writeMTDIR(ks10_t::mtDIR_CLRTM);
        }

    } while (!done);

    DEBUG_RDREV("TAPE: Unit %d: Read Reverse Done.\n", unit);
}

//!
//! \brief
//!    This function looks for a tape command to process. If a command is
//!    found, the command is decoded and dispatched to be processed.
//!

void tape_t::processCommand(void) {

    uint64_t mtDIR    = ks10_t::readMTDIR();
    uint8_t  function = getFUN(mtDIR);
    uint8_t  format   = getFMT(mtDIR);
    uint8_t  density  = getDEN(mtDIR);

    //
    // Check for something to do
    // Ready negating indicates there is something to do...
    //

    if (!isREADY(mtDIR)) {

        if (getSS(mtDIR) == unit) {

            DEBUG_TOP("TAPE: Unit %d: Function was \"%s\" (0%02o), Density was \"%s\" (0%02o), Format was \"%s\" (0%02o), Slave was %d.\n",
                      unit, mt_t::printFUN(function), function, mt_t::printDEN(density), density, mt_t::printFMT(format), format, getSS(mtDIR));

            //
            // Only data transfers depend on the format.  The TM03 sets FMTE
            // and aborts a transfer with any other format, so it doesn't get
            // here.  Motion commands such as rewind work with any format.
            //

            bool xfer = ((function == 024) ||           // Write check forward
                         (function == 027) ||           // Write check reverse
                         (function == 030) ||           // Write forward
                         (function == 034) ||           // Read forward
                         (function == 037));            // Read reverse

            if (!xfer || (format == f_CORDMP) || (format == f_COMPAT)) {

#ifdef DEBUG_REGS
                mt_t::dumpMTCS1(03772440);
                mt_t::dumpMTCS2(03772450);
                mt_t::dumpMTMR(03772464);
                mt_t::dumpMTDS(03772452);
                mt_t::dumpMTER(03772454);
                mt_t::dumpMTWC(03772442);
                mt_t::dumpMTFC(03772446);
                mt_t::dumpMTTC(03772472);
#endif

                //
                // EOT from running off the end of the tape file lasts until the
                // next command.
                //

                physEOT = false;

                //
                // Rewind, unload and read-in preset
                //
                //  A real TM03 reports DRY as soon as a rewind starts and
                //  can run commands on other slaves while this one
                //  rewinds.  Acknowledge the command first so that the
                //  formatter is free, rewind in this thread, then tell the
                //  FPGA that this slave reached BOT (mtDIR[REWDONE]).  The
                //  FPGA then clears this slave's PIP, sets its BOT, clears
                //  its EOT and raises ATA and SSC.
                //
                //  The BOT and EOT updates below are not used: they go to
                //  the slave of the formatter's current command, which may
                //  be another slave by then.
                //

                if ((function == 001) || (function == 003) || (function == 010)) {
                    ks10_t::writeMTDIR(ks10_t::mtDIR_READY);
                    switch (function) {
                        case 001:
                            unload(mtDIR);
                            break;
                        case 003:
                            rewind(mtDIR);
                            break;
                        case 010:
                            preset(mtDIR);
                            break;
                    }
                    statBOT = true;
                    statEOT = false;
                    DEBUG_BOTEOT("TAPE: Unit %d: BOT is true.\n", unit);
                    ks10_t::writeMTDIRHI(ks10_t::mtDIR_REWDONE | ((uint64_t)(unit & 7) << 56));
                    return;
                }

                switch (function) {
                    case 000:
                        DEBUG_TOP("TAPE: NOP\n");
                        break;
                    case 012:
                        erase(mtDIR);
                        break;
                    case 013:
                        writeTapeMark(mtDIR);
                        break;
                    case 014:
                        spaceForward(mtDIR);
                        break;
                    case 015:
                        spaceReverse(mtDIR);
                        break;
                    case 024:
                        writeCheckForward(mtDIR);
                        break;
                    case 027:
                        writeCheckReverse(mtDIR);
                        break;
                    case 030:
                        writeForward(mtDIR);
                        break;
                    case 034:
                        readForward(mtDIR);
                        break;
                    case 037:
                        readReverse(mtDIR);
                        break;
                    default:
                        DEBUG_TOP("TAPE: Unrecognized function.\n");
                        break;
                }

                //
                // Update BOT and EOT based on file position.
                //
                // The number of bytes per tape is a function of tape length and
                // density
                //
                // BOT and EOT are written after every command, not only when
                // they change.  The FPGA keeps them per slave and they can be
                // left over from another tape: after "mt unload" the slave is
                // at BOT, and a tape mounted next starts with statBOT false.
                // Writing only on a change then never cleared BOT, so the
                // FPGA reported BOT for the whole tape and completed rewinds
                // at once without moving the file.
                //

                long fpos  = ftell(fp);
                int  bpt   = bytes_per_tape(density);
                bool isBOT = (fpos == 0);
                bool isEOT = (fpos > bpt) || physEOT;

                if (isBOT != statBOT) {
                    DEBUG_BOTEOT("TAPE: Unit %d: BOT is %s.\n", unit, isBOT ? "true" : "false");
                }
                statBOT = isBOT;
                ks10_t::writeMTDIR(isBOT ? ks10_t::mtDIR_SETBOT : ks10_t::mtDIR_CLRBOT);

                if (isEOT != statEOT) {
                    DEBUG_BOTEOT("TAPE: Unit %d: EOT is %s.\n", unit, isEOT ? "true" : "false");
                }
                statEOT = isEOT;
                ks10_t::writeMTDIR(isEOT ? ks10_t::mtDIR_SETEOT : ks10_t::mtDIR_CLREOT);

                DEBUG_POS("TAPE: Unit %d: fpos = %ld (0x%08lx) \n", unit, fpos, fpos);

#ifdef DEBUG_REGS
                mt_t::dumpMTCS1(03772440);
                mt_t::dumpMTCS2(03772450);
                mt_t::dumpMTMR(03772464);
                mt_t::dumpMTDS(03772452);
                mt_t::dumpMTER(03772454);
                mt_t::dumpMTWC(03772442);
                mt_t::dumpMTFC(03772446);
                mt_t::dumpMTTC(03772472);
#endif

            } else {
                printf("TAPE: Unit %d: Unsupported PDP10 Tape Format. Format was 0%o\n", unit, format);
            }

            ks10_t::writeMTDIR(ks10_t::mtDIR_READY);
        }
    }
}

//!
//! \brief
//!    Validate the tape file.
//!
//! \details
//!    This function verifies that:
//!
//!    #. We can follow the records from the beginning to end of the file.
//!
//!    #. The header and footer are identical. That implies that we could follow
//!       the records from the end to the beginning of the file also.
//!
//!    #. There is a logical EOT (two tape marks) immediatly preceeding the
//!       physical EOT.
//!

void tape_t::validate(void) {

    padOdd = true;

    //
    // An empty file is a blank tape.  There is nothing to validate.
    //

    if (fsize == 0) {
        printf("TAPE: Unit %d: Tape file is blank.\n", unit);
        return;
    }

    //
    // Try the SIMH layout (odd length records padded) first, then the layout
    // without padding.
    //

    bool logicalEOT = false;
    bool physicalEOT = false;
    bool mismatch = validateWalk(logicalEOT, physicalEOT);
    if (mismatch) {
        padOdd = false;
        mismatch = validateWalk(logicalEOT, physicalEOT);
        if (mismatch) {
            padOdd = true;
            validateWalk(logicalEOT, physicalEOT);
        }
    }

    fseek(fp, 0L, SEEK_SET);

    if (mismatch) {
        printf("TAPE: Unit %d: %sTape file is invalid. Found header and footer mismatches.%s\n", unit, vt100fg_red, vt100at_rst);
    } else if (physicalEOT && !logicalEOT) {
        printf("TAPE: Unit %d: %sTape file is invalid. Missing logical EOT.%s\n", unit, vt100fg_red, vt100at_rst);
    } else if (!padOdd) {
        printf("TAPE: Unit %d: Tape file is valid. Odd length records are not padded.\n", unit);
    } else {
        printf("TAPE: Unit %d: Tape file is valid.\n", unit);
    }
}

//!
//! \brief
//!    Follow the records of the tape file from the beginning.
//!
//! \details
//!    The record lengths are rounded with padded(), so this checks the tape
//!    file against the current odd length record layout.
//!
//! \returns
//!    True if a header and footer did not match.
//!

bool tape_t::validateWalk(bool &logicalEOT, bool &physicalEOT) {

    fseek(fp, 0L, SEEK_SET);

    bool lastTM = false;
    bool mismatch = false;
    logicalEOT = false;
    physicalEOT = false;
    for (;;) {
        uint32_t header = readHeader();
        DEBUG_VALIDATE("TAPE: Unit %d: Header = 0x%08x, pos=%ld\n", unit, header, ftell(fp));
        if (header == h_GAP) {
            lastTM = false;
            logicalEOT = false;
        } else if (header == h_EOT) {
            DEBUG_VALIDATE("TAPE: Unit %d: Physical EOT.\n", unit);
            physicalEOT = true;
            break;
        } else if (header == h_ERR) {
            DEBUG_VALIDATE("TAPE: Unit %d: Error.\n", unit);
            break;
        } else if ((header == h_TM) && !lastTM) {
            lastTM = true;
            logicalEOT = false;
            DEBUG_VALIDATE("TAPE: Unit %d: Tape Mark.\n", unit);
        } else if ((header == h_TM) && lastTM) {
            logicalEOT = true;
            DEBUG_VALIDATE("TAPE: Unit %d: Logical EOT\n", unit);
            break;
        } else if ((header >= 0xff000000) && (header <= 0xffff0000)) {
            DEBUG_VALIDATE("TAPE: Unit %d: Tape Error.\n", unit);
            break;
        } else {
            lastTM = false;
            uint32_t length = header & 0xffff;
            fseek(fp, padded(length), SEEK_CUR);
            uint32_t footer = readHeader();
            DEBUG_VALIDATE("TAPE: Unit %d: Footer = 0x%08x, pos=%ld\n", unit, footer, ftell(fp));
            if (header != footer) {
                DEBUG_VALIDATE("TAPE: Unit %d: Header and footer mismatch.\n", unit);
                mismatch = true;
                break;
            }
        }
    }

    return mismatch;
}

//!
//! \brief
//!   Close the file
//!

void tape_t::close(void) {
    fclose(fp);
}

//!
//! \brief
//!    This is a std::thread that is started when the tape file is mounted.
//!

void tape_t::processThread(void) {

    printf("TAPE: Unit %d: Tape thread started.\n", unit);

    while (attached) {
        processCommand();
        usleep(10);
    };

    close();
    printf("TAPE: Unit %d: Tape thread exited.\n", unit);

}

//!
//! \brief
//!    Constructor
//!
//! \details
//!    This function initializes the object, validates the tape file, and starts a
//!    thread to process requests.
//!
//! \param [in] unit -
//!    Tape unit number.
//!
//! \param [in] fp -
//!    FILE pointer to open tape file.
//!
//! \param [in] length -
//!    Length of the tape file in feet.
//!
//! \param [in] attached -
//!    Reference to atomic variable that indicates that the tape file is attached. When
//!    'attached' negates, the thread should exit.
//!
//! \param [in] debug -
//!    Enable various types a vebose debugging.
//!
//! \note:
//!    Standard tape lengths were 800 feet, 2400 feet, and 3600 feet.
//!

tape_t::tape_t(unsigned int unit, FILE *fp, unsigned int tapeLength, std::atomic<bool> &attached, off_t fsize, uint32_t &debug) :
    unit(unit),
    attached(attached),
    tapeLength(tapeLength),
    debug(debug),
    fsize(fsize),
    filcnt(1),
    objcnt(1),
    reccnt(1),
    statBOT(false),
    statEOT(false),
    physEOT(false),
    lastTM(true),
    fp(fp) {

        //
        // Verify that the tape file is valid
        //

        validate();

        //
        // Start the process thread to handle requests
        //

        thread = std::thread(&tape_t::processThread, this);
}

