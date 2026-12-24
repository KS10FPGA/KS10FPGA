//******************************************************************************
//
//  KS10 Console Microcontroller
//
//! \brief
//!    KS10 Microcode Listing Reader
//!
//! \details
//!    This object reads a KS10 microcode listing (for example the DEC
//!    microcode cram4k.mcr or the ITS microcode mcr.262) and extracts the
//!    Control ROM (CROM) contents, the same way crom.awk does when the FPGA
//!    is built.
//!
//!    It also finds the microcode addresses that the CPU hardware watches
//!    for.  These are found from labels in the listing so that they are
//!    correct for any version of the microcode:
//!
//!    - NICOND-FETCH: the J field of the word labelled DONE.
//!    - STRTIO:       the address of the word labelled STRTIO.
//!    - PIOFF0:       the J field of the first LOAD PI word after PI10.
//!    - PIOFF1:       the J field of the first LOAD PI word after XJEN.
//!
//!    Microcode for a KS10 with a 2K word control store (addresses 0000 to
//!    3777 only, like the ITS microcode) is loaded into both halves of the
//!    4K CROM.  A 2K machine only decodes 11 address bits and the hardware
//!    page fail address (7777 here) reaches the page fail handler at 3777.
//!    Dispatches and skips only change the low bits of the J field, so 2K
//!    microcode reaches the upper half only through a page fail.
//!
//!    The Dispatch ROM (DROM) is not loaded.  The DEC and ITS microcode have
//!    the same DROM.
//!
//! \file
//!    ucode.hpp
//
//******************************************************************************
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
//

#ifndef __UCODE_HPP
#define __UCODE_HPP

#include <stdio.h>
#include <stdint.h>
#include <string.h>
#include <ctype.h>

#include <string>
#include <vector>
#include <map>
#include <fstream>

//!
//! \brief
//!    KS10 Microcode Listing Reader
//!

class ucode_t {

    public:

        static const unsigned int size   = 4096;    //!< CROM words
        static const unsigned int half   = 2048;    //!< 2K control store words
        static const unsigned int fields = 9;       //!< 12-bit fields per microword

        //!
        //! Microcode addresses used by the CPU hardware.  The order is the
        //! same as ks10_t::uchook_t.
        //!

        enum hook_t {
            hookFETCH  = 0,                         //!< NICOND-FETCH
            hookSTRTIO = 1,                         //!< STRTIO
            hookPIOFF0 = 2,                         //!< J after the PI10 LOAD PI
            hookPIOFF1 = 3,                         //!< J after the XJEN LOAD PI
            numHOOKS   = 4,
        };

        uint16_t     word[size][fields];            //!< CROM contents (field 0 is J)
        bool         used[size];                    //!< Word is in the listing
        unsigned int count;                         //!< Number of words in the listing
        bool         is2K;                          //!< 2K microcode, loaded twice
        unsigned int hook[numHOOKS];                //!< Hook addresses
        std::string  error;                         //!< Why read() failed

        //!
        //! \brief
        //!    Name of a hook, for messages.
        //!

        static const char *hookName(unsigned int h) {
            static const char *names[numHOOKS] = {
                "NICOND-FETCH",
                "STRTIO",
                "PI10 LOAD PI J",
                "XJEN LOAD PI J",
            };
            return (h < numHOOKS) ? names[h] : "?";
        }

        //!
        //! \brief
        //!    Read a microcode listing.
        //!
        //! \returns
        //!    true if the listing was read and all of the hook addresses were
        //!    found, otherwise false with the reason in error.
        //!

        bool read(const char *filename) {

            memset(word, 0, sizeof(word));
            memset(used, 0, sizeof(used));
            count = 0;
            is2K = false;
            error.clear();
            words.clear();
            labels.clear();

            std::ifstream f(filename);
            if (!f) {
                error = std::string("can't open ") + filename;
                return false;
            }

            std::string line;
            std::string pending;                    // source text since the last word
            std::vector<std::string> pendingLabels; // labels since the last word
            unsigned int lineno = 0;

            while (std::getline(f, line)) {
                lineno++;
                if (!line.empty() && line[line.size() - 1] == '\r') {
                    line.erase(line.size() - 1);
                }

                //
                // Source text and label on this line, if any
                //

                std::string text = sourceText(line);
                std::string label = labelOf(text);
                if (!label.empty()) {
                    pendingLabels.push_back(label);
                }
                pending += text;
                pending += '\n';

                //
                // Microword: "U aaaa, ffff,ffff,ffff,ffff,ffff,ffff,ffff,ffff,ffff"
                //

                unsigned int addr;
                uint16_t f9[fields];
                if (parseWord(line, addr, f9)) {
                    if (used[addr]) {
                        char buf[80];
                        sprintf(buf, "line %u: CROM address %04o is defined twice", lineno, addr);
                        error = buf;
                        return false;
                    }
                    memcpy(word[addr], f9, sizeof(f9));
                    used[addr] = true;
                    count++;
                    words.push_back(src_t(addr, pending));
                    for (size_t i = 0; i < pendingLabels.size(); i++) {
                        if (labels.find(pendingLabels[i]) == labels.end()) {
                            labels[pendingLabels[i]] = words.size() - 1;
                        }
                    }
                    pending.clear();
                    pendingLabels.clear();
                }
            }

            if (count == 0) {
                error = std::string(filename) + " has no microcode";
                return false;
            }

            //
            // 2K microcode: copy it into the upper half of the CROM
            //

            is2K = true;
            for (unsigned int addr = half; addr < size; addr++) {
                if (used[addr]) {
                    is2K = false;
                    break;
                }
            }
            if (is2K) {
                memcpy(word[half], word[0], half * sizeof(word[0]));
            }

            //
            // Find the hook addresses
            //

            int w;

            if ((w = labelWord("DONE")) < 0) {
                return false;
            }
            hook[hookFETCH] = word[words[w].addr][0];

            if ((w = labelWord("STRTIO")) < 0) {
                return false;
            }
            hook[hookSTRTIO] = words[w].addr;

            if ((w = loadPI("PI10")) < 0) {
                return false;
            }
            hook[hookPIOFF0] = word[words[w].addr][0];

            if ((w = loadPI("XJEN")) < 0) {
                return false;
            }
            hook[hookPIOFF1] = word[words[w].addr][0];

            return true;
        }

        //!
        //! \brief
        //!    Convert a microword to the four CROM data registers.
        //!
        //! \details
        //!    data[0] = bits 76:107, data[1] = bits 44:75, data[2] = bits
        //!    12:43 and data[3] = bits 0:11.  Bit 0 is the MSB of field 0.
        //!

        static void toRegs(const uint16_t f[fields], uint32_t data[4]) {
            data[0] = bits(f, 76, 32);
            data[1] = bits(f, 44, 32);
            data[2] = bits(f, 12, 32);
            data[3] = bits(f,  0, 12);
        }

        //!
        //! \brief
        //!    Convert the four CROM data registers to a microword.
        //!

        static void fromRegs(const uint32_t data[4], uint16_t f[fields]) {
            memset(f, 0, fields * sizeof(f[0]));
            putBits(f, 76, 32, data[0]);
            putBits(f, 44, 32, data[1]);
            putBits(f, 12, 32, data[2]);
            putBits(f,  0, 12, data[3]);
        }

        //!
        //! \brief
        //!    Check for the DEC serial number microword.
        //!
        //! \details
        //!    The DEC microcode has the CPU serial number in the last two
        //!    fields of the word at 1700.  crom.awk checks the other fields
        //!    before it changes the serial number, and so does this.
        //!

        static bool isSerialWord(unsigned int addr, const uint16_t f[fields]) {
            static const uint16_t dec[7] = {00137, 03771, 00005, 04374, 04007, 00700, 00000};
            return (addr == serialADDR) && (memcmp(f, dec, sizeof(dec)) == 0);
        }

        static const unsigned int serialADDR = 01700;   //!< Serial number microword

        //!
        //! \brief
        //!    Set the serial number in the DEC serial number word.
        //!
        //! \details
        //!    Like crom.awk, this only changes the word if it still has the
        //!    DEC placeholder serial number (4097), unless force is set.
        //!    The ITS microcode has its own serial number in this word.
        //!
        //! \returns
        //!    true if the serial number was set.
        //!

        bool setSerial(unsigned int serial, bool force) {
            if (!used[serialADDR] || !isSerialWord(serialADDR, word[serialADDR])) {
                return false;
            }
            if (!force && ((word[serialADDR][7] != 1) || (word[serialADDR][8] != 1))) {
                return false;
            }
            word[serialADDR][7] = (serial >> 12) & 07777;
            word[serialADDR][8] = (serial >>  0) & 07777;
            if (is2K) {
                memcpy(word[serialADDR + half], word[serialADDR], sizeof(word[0]));
            }
            return true;
        }

    private:

        //!
        //! Microword source text, in listing order
        //!

        struct src_t {
            unsigned int addr;
            std::string  text;
            src_t(unsigned int a, const std::string &t) : addr(a), text(t) {}
        };

        std::vector<src_t> words;                   //!< Microwords in listing order
        std::map<std::string, size_t> labels;       //!< Label to index in words

        //!
        //! \brief
        //!    Get count bits starting at bit first (bit 0 is the MSB).
        //!

        static uint32_t bits(const uint16_t f[fields], unsigned int first, unsigned int count) {
            uint32_t ret = 0;
            for (unsigned int i = first; i < first + count; i++) {
                ret = (ret << 1) | ((f[i / 12] >> (11 - i % 12)) & 1);
            }
            return ret;
        }

        //!
        //! \brief
        //!    Put count bits starting at bit first (bit 0 is the MSB).
        //!

        static void putBits(uint16_t f[fields], unsigned int first, unsigned int count, uint32_t data) {
            for (unsigned int i = first + count; i-- > first; ) {
                if (data & 1) {
                    f[i / 12] |= 1 << (11 - i % 12);
                }
                data >>= 1;
            }
        }

        //!
        //! \brief
        //!    Parse a microword line.
        //!

        static bool parseWord(const std::string &line, unsigned int &addr, uint16_t f[fields]) {
            const char *p = line.c_str();
            if (p[0] != 'U' || p[1] != ' ') {
                return false;
            }
            p += 2;
            if (!octal(p, 4, addr) || *p != ',') {
                return false;
            }
            p++;
            for (unsigned int i = 0; i < fields; i++) {
                while (*p == ' ') {
                    p++;
                }
                unsigned int v;
                if (!octal(p, 4, v)) {
                    return false;
                }
                f[i] = v;
                if (i < fields - 1) {
                    if (*p != ',') {
                        return false;
                    }
                    p++;
                }
            }
            return true;
        }

        //!
        //! \brief
        //!    Read exactly n octal digits.
        //!

        static bool octal(const char *&p, unsigned int n, unsigned int &v) {
            v = 0;
            for (unsigned int i = 0; i < n; i++) {
                if (p[i] < '0' || p[i] > '7') {
                    return false;
                }
                v = (v << 3) | (p[i] - '0');
            }
            p += n;
            return true;
        }

        //!
        //! \brief
        //!    Get the source text of a listing line, without the comment.
        //!
        //! \details
        //!    The source text follows "; <line number><tab>".  Lines without
        //!    that (page headers) have no source text.
        //!

        static std::string sourceText(const std::string &line) {
            for (size_t i = line.find("; "); i != std::string::npos; i = line.find("; ", i + 1)) {
                size_t j = i + 2;
                while (j < line.size() && line[j] == ' ') {
                    j++;
                }
                size_t k = j;
                while (k < line.size() && isdigit((unsigned char)line[k])) {
                    k++;
                }
                if (k > j && k < line.size() && line[k] == '\t') {
                    std::string text = line.substr(k + 1);
                    size_t c = text.find(';');
                    if (c != std::string::npos) {
                        text.erase(c);
                    }
                    return text;
                }
            }
            return "";
        }

        //!
        //! \brief
        //!    Get the label defined by a line of source text, if any.
        //!
        //! \details
        //!    A label is at the start of the text, after an optional
        //!    "=0101" address constraint, and ends with a colon.  Numbers
        //!    ("1400:") are addresses, not labels.
        //!

        static std::string labelOf(const std::string &text) {
            size_t i = 0;
            while (i < text.size() && isspace((unsigned char)text[i])) {
                i++;
            }
            if (i < text.size() && text[i] == '=') {
                while (i < text.size() && !isspace((unsigned char)text[i])) {
                    i++;
                }
                while (i < text.size() && isspace((unsigned char)text[i])) {
                    i++;
                }
            }
            size_t j = i;
            bool digits = true;
            while (j < text.size() && (isalnum((unsigned char)text[j]) || strchr(".-$%#", text[j]))) {
                if (!isdigit((unsigned char)text[j])) {
                    digits = false;
                }
                j++;
            }
            if (j > i && !digits && j < text.size() && text[j] == ':') {
                return text.substr(i, j - i);
            }
            return "";
        }

        //!
        //! \brief
        //!    Find the word that a label is on.
        //!

        int labelWord(const char *label) {
            std::map<std::string, size_t>::const_iterator it = labels.find(label);
            if (it == labels.end()) {
                error = std::string("label ") + label + " not found";
                return -1;
            }
            return it->second;
        }

        //!
        //! \brief
        //!    Find the first LOAD PI word (not CALL LOAD PI) after a label.
        //!

        int loadPI(const char *label) {
            int w = labelWord(label);
            if (w < 0) {
                return -1;
            }
            for (size_t i = w; i < words.size() && i < (size_t)w + 8; i++) {
                const std::string &t = words[i].text;
                for (size_t p = t.find("LOAD PI"); p != std::string::npos; p = t.find("LOAD PI", p + 1)) {
                    bool call = (p >= 5) && (t.compare(p - 5, 5, "CALL ") == 0);
                    bool whole = (p == 0 || !isalnum((unsigned char)t[p - 1])) &&
                                 (p + 7 >= t.size() || !isalnum((unsigned char)t[p + 7]));
                    if (!call && whole) {
                        return i;
                    }
                }
            }
            error = std::string("no LOAD PI after label ") + label;
            return -1;
        }
};

#endif
