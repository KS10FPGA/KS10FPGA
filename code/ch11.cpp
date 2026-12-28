//******************************************************************************
//
//  KS10 Console Microcontroller
//
//! \brief
//!    CH11 Chaosnet Interface Bridge
//!
//! \details
//!    The FPGA CH11 keeps one transmit and one receive packet buffer.  This
//!    bridge moves the packets between those buffers and a Chaosnet over UDP
//!    (CHUDP) peer, the way the SIMH CH11 does:
//!
//!    - Each UDP datagram is a 4 byte CHUDP header (version 1, function 1,
//!      0, 0) followed by the packet as big-endian 16-bit words, including
//!      the three trailer words (destination, source, check).
//!
//!    - Transmit: the KS10 writes the packet and the hardware destination.
//!      The bridge adds the source (our node address) and the check word.
//!
//!    - Receive: the bridge checks the check word (a bad one sets the CH11
//!      ERR bit) and drops packets that are not for us, unless the KS10 has
//!      set SPY.  While the CH11 receive buffer is full the bridge keeps up to
//!      eight packets; after that it drops them and counts them in LOST.
//!
//!    The check word is the Chaosnet checksum (one's complement sum of the
//!    words), not the CRC-16 of the real cable.  ITS does not check it.
//!
//! \file
//!    ch11.cpp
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

#include <atomic>
#include <deque>
#include <string>
#include <thread>
#include <vector>

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <sys/socket.h>

#include "ks10.hpp"
#include "ch11.hpp"

namespace {

    const size_t   maxRxWords  = 255;           // CH11 receive buffer (words)
    const size_t   maxQueue    = 8;             // Packets kept while the CH11 is full
    const unsigned maxTxdTries = 1000;          // Reads of CHTXD before giving up

    //
    // Configuration and state shared with the bridge thread
    //

    std::atomic<bool> running(false);           // Bridge thread should run
    std::atomic<bool> active(false);            // Bridge thread is running
    std::atomic<bool> trace(false);             // Print each packet

    unsigned int       cfgLport;                // Local UDP port
    unsigned int       cfgRport;                // Peer UDP port
    std::string        cfgRhost;                // Peer host
    struct sockaddr_in peerAddr;                // Peer address

    std::atomic<unsigned long> statTxPkts(0);   // Packets sent to the peer
    std::atomic<unsigned long> statTxLoop(0);   // Packets looped back (LUP)
    std::atomic<unsigned long> statTxErrs(0);   // Packets that could not be sent
    std::atomic<unsigned long> statTxOvf(0);    // Packets longer than the CH11 buffer
    std::atomic<unsigned long> statRxPkts(0);   // Packets given to the CH11
    std::atomic<unsigned long> statRxBad(0);    // Datagrams with a bad CHUDP header or length
    std::atomic<unsigned long> statRxSum(0);    // Packets with a bad check word
    std::atomic<unsigned long> statRxFilt(0);   // Packets for other nodes
    std::atomic<unsigned long> statRxLost(0);   // Packets lost because the CH11 was full

    //
    // Chaosnet checksum: one's complement of the one's complement sum
    //

    uint16_t checksum(const std::vector<uint16_t> &w, size_t count) {
        uint32_t sum = 0;
        for (size_t i = 0; i < count; i++) {
            sum += w[i];
        }
        while (sum > 0xffff) {
            sum = (sum & 0xffff) + (sum >> 16);
        }
        return sum ^ 0xffff;
    }

    void printPkt(const char *dir, const std::vector<uint16_t> &w) {
        printf("KS10: CH11 %s %3zu words:", dir, w.size());
        for (size_t i = 0; (i < w.size()) && (i < 8); i++) {
            printf(" %06o", w[i]);
        }
        if (w.size() >= 3) {
            printf(" ... dest %o src %o chk %06o", w[w.size() - 3], w[w.size() - 2], w[w.size() - 1]);
        }
        printf("\n");
    }

    //
    // Read the packet the KS10 has asked to send.  Returns the words
    // (data and hardware destination), or an empty vector when the FPGA
    // stopped returning words.
    //

    bool readTxPacket(unsigned int len, std::vector<uint16_t> &w) {
        w.clear();
        for (unsigned int i = 0; i < len; i++) {
            unsigned int tries = 0;
            uint32_t txd;
            do {
                txd = ks10_t::readCHTXD();
            } while (!(txd & ks10_t::chtxdVALID) && (++tries < maxTxdTries));
            if (!(txd & ks10_t::chtxdVALID)) {
                return false;
            }
            w.push_back(txd & ks10_t::chtxdDATA);
        }
        return true;
    }

    //
    // Give a packet to the CH11 receive buffer
    //

    void writeRxPacket(const std::vector<uint16_t> &w, bool bad) {
        ks10_t::writeCHCMD(ks10_t::chcmdRXRST);
        for (auto word : w) {
            ks10_t::writeCHRXD(word);
        }
        ks10_t::writeCHCMD(ks10_t::chcmdRXCMT | (bad ? (uint32_t)ks10_t::chcmdRXERR : 0u));
    }

    struct rxPacket_t {
        std::vector<uint16_t> words;
        bool bad;
    };

    void queueRx(std::deque<rxPacket_t> &queue, const std::vector<uint16_t> &w, bool bad) {
        if (queue.size() >= maxQueue) {
            statRxLost++;
            ks10_t::writeCHCMD(ks10_t::chcmdLOST);
        } else {
            queue.push_back({w, bad});
        }
    }

    //
    // Bridge thread
    //

    void bridgeThread(void) {

        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        if (fd >= 0) {
            struct sockaddr_in addr;
            memset(&addr, 0, sizeof(addr));
            addr.sin_family      = AF_INET;
            addr.sin_addr.s_addr = htonl(INADDR_ANY);
            addr.sin_port        = htons(cfgLport);
            if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
                printf("KS10: CH11 cannot use UDP port %u: %s\n", cfgLport, strerror(errno));
                close(fd);
                fd = -1;
            } else {
                fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
            }
        }
        if (fd < 0) {
            active = false;
            running = false;
            return;
        }

        ks10_t::writeCHCCR((ks10_t::readCHCCR() & ks10_t::chccrNODE) | ks10_t::chccrENABLE);

        std::deque<rxPacket_t> rxQueue;
        std::vector<uint16_t>  w;
        uint8_t buf[2048];

        while (running) {
            bool busy = false;
            const uint32_t ccr  = ks10_t::readCHCCR();
            const uint16_t node = ccr & ks10_t::chccrNODE;

            //
            // Transmit
            //

            if (ccr & ks10_t::chccrTXRDY) {
                const unsigned int len = ks10_t::chccrTXLEN(ccr);
                if (len >= 256) {
                    statTxOvf++;
                }
                if (readTxPacket(len, w) && (len > 0) && (len < 256)) {
                    w.push_back(node);
                    w.push_back(checksum(w, w.size()));
                    if (trace) {
                        printPkt(ccr & ks10_t::chccrLUP ? "LOOP" : "TX  ", w);
                    }
                    if (ccr & ks10_t::chccrLUP) {
                        statTxLoop++;
                        queueRx(rxQueue, w, false);
                    } else {
                        std::vector<uint8_t> pkt = {1, 1, 0, 0};
                        for (auto word : w) {
                            pkt.push_back(word >> 8);
                            pkt.push_back(word & 0xff);
                        }
                        if ((cfgRport != 0) &&
                            (sendto(fd, pkt.data(), pkt.size(), 0, (struct sockaddr *)&peerAddr, sizeof(peerAddr)) == (ssize_t)pkt.size())) {
                            statTxPkts++;
                        } else {
                            statTxErrs++;
                        }
                    }
                } else {
                    statTxErrs++;
                }
                ks10_t::writeCHCMD(ks10_t::chcmdTXDONE);
                busy = true;
            }

            //
            // Receive
            //

            for (int i = 0; i < 8; i++) {
                ssize_t n = recv(fd, buf, sizeof(buf), 0);
                if (n < 0) {
                    break;
                }
                busy = true;
                if ((n < 4 + 6) || (buf[0] != 1) || (buf[1] != 1)) {
                    statRxBad++;
                    continue;
                }
                w.clear();
                for (ssize_t j = 4; j < n; j += 2) {
                    w.push_back((buf[j] << 8) | ((j + 1 < n) ? buf[j + 1] : 0));
                }
                if (w.size() > maxRxWords) {
                    statRxBad++;
                    continue;
                }
                const bool bad = (checksum(w, w.size()) != 0);
                if (bad) {
                    statRxSum++;
                }
                const uint16_t dest = w[w.size() - 3];
                if (trace) {
                    printPkt("RX  ", w);
                }
                if ((dest != node) && (dest != 0) && !(ccr & ks10_t::chccrSPY)) {
                    statRxFilt++;
                    continue;
                }
                queueRx(rxQueue, w, bad);
            }

            //
            // Give the oldest packet to the CH11 when its buffer is free
            //

            if (!rxQueue.empty() && (ks10_t::readCHCCR() & ks10_t::chccrRXFREE)) {
                writeRxPacket(rxQueue.front().words, rxQueue.front().bad);
                rxQueue.pop_front();
                statRxPkts++;
                busy = true;
            }

            if (!busy) {
                usleep(1000);
            }
        }

        close(fd);
        ks10_t::writeCHCCR(ks10_t::readCHCCR() & ks10_t::chccrNODE);
        active = false;
    }
}

//!
//! \brief
//!    Set the CH11 node address.  ITS reads it at boot.
//!

void ch11_t::setNode(uint16_t node) {
    ks10_t::writeCHCCR((ks10_t::readCHCCR() & ks10_t::chccrENABLE) | node);
}

//!
//! \brief
//!    Get the CH11 node address
//!

uint16_t ch11_t::getNode(void) {
    return ks10_t::readCHCCR() & ks10_t::chccrNODE;
}

//!
//! \brief
//!    Attach the CH11 to a CHUDP peer
//!
//! \param lport -
//!    Local UDP port.
//!
//! \param rhost -
//!    Peer host name or address, or NULL to receive only.
//!
//! \param rport -
//!    Peer UDP port.
//!
//! \param trc -
//!    Print each packet when true.
//!
//! \returns
//!    True if the bridge was started.
//!

bool ch11_t::attach(unsigned int lport, const char *rhost, unsigned int rport, bool trc) {
    if (active) {
        printf("KS10: CH11 is already attached.  Detach it first.\n");
        return false;
    }
    memset(&peerAddr, 0, sizeof(peerAddr));
    if (rhost && (inet_pton(AF_INET, rhost, &peerAddr.sin_addr) == 1)) {
        peerAddr.sin_family = AF_INET;
        peerAddr.sin_port   = htons(rport);
    } else if (rhost) {
        struct addrinfo hints;
        struct addrinfo *res;
        memset(&hints, 0, sizeof(hints));
        hints.ai_family   = AF_INET;
        hints.ai_socktype = SOCK_DGRAM;
        int err = getaddrinfo(rhost, NULL, &hints, &res);
        if (err != 0) {
            printf("KS10: CH11 cannot find host \"%s\": %s\n", rhost, gai_strerror(err));
            return false;
        }
        peerAddr = *(struct sockaddr_in *)res->ai_addr;
        peerAddr.sin_port = htons(rport);
        freeaddrinfo(res);
    }
    if (getNode() == 0) {
        printf("KS10: CH11 warning: the node address is 0.  Set it with \"ch config --node=<octal>\".\n");
    }
    cfgLport = lport;
    cfgRhost = rhost ? rhost : "";
    cfgRport = rhost ? rport : 0;
    trace    = trc;
    statTxPkts = statTxLoop = statTxErrs = statTxOvf = 0;
    statRxPkts = statRxBad = statRxSum = statRxFilt = statRxLost = 0;
    running = true;
    active  = true;
    std::thread(bridgeThread).detach();
    usleep(10000);
    return active;
}

//!
//! \brief
//!    Detach the CH11 from the network
//!

void ch11_t::detach(void) {
    if (!active) {
        printf("KS10: CH11 is not attached.\n");
        return;
    }
    running = false;
    while (active) {
        usleep(1000);
    }
    printf("KS10: CH11 detached.\n");
}

//!
//! \brief
//!    Turn packet tracing on or off
//!

void ch11_t::setTrace(bool trc) {
    trace = trc;
}

//!
//! \brief
//!    Print the CH11 registers.  Only the registers that can be read without
//!    side effects are read (not RBF or XMT).
//!

void ch11_t::dumpRegs(void) {
    ks10_t::nxmnxd();
    uint16_t csr = ks10_t::readIO16(baseADDR + 0);
    uint16_t myn = ks10_t::readIO16(baseADDR + 2);
    uint16_t rbc = ks10_t::readIO16(baseADDR + 6);
    if (ks10_t::nxmnxd()) {
        printf("KS10: The CH11 did not respond.  This FPGA image has no CH11.\n");
        return;
    }
    printf("KS10: CH11 Registers:\n"
           "      CSR: %06o%s%s%s%s%s%s%s%s%s, LOST=%o\n"
           "      MYN: %06o\n"
           "      RBC: %06o\n",
           csr,
           (csr & 0000001) ? " BSY" : "",
           (csr & 0000002) ? " LUP" : "",
           (csr & 0000004) ? " SPY" : "",
           (csr & 0000020) ? " REN" : "",
           (csr & 0000040) ? " TEN" : "",
           (csr & 0000100) ? " TAB" : "",
           (csr & 0000200) ? " TDN" : "",
           (csr & 0040000) ? " ERR" : "",
           (csr & 0100000) ? " RDN" : "",
           (csr >> 9) & 017, myn, rbc);
}

//!
//! \brief
//!    Print the bridge status
//!

void ch11_t::status(void) {
    uint32_t ccr = ks10_t::readCHCCR();
    printf("      Node  : %o%s\n", ccr & ks10_t::chccrNODE,
           (ccr & ks10_t::chccrNODE) ? "" : " (not set: use \"ch config --node=<octal>\")");
    if (!active) {
        printf("      Bridge: not attached\n");
        return;
    }
    printf("      Bridge: attached, UDP port %u, peer %s\n"
           "      CHCCR : 0x%08x\n"
           "      Sent %lu, looped back %lu, send errors %lu, too long %lu\n"
           "      Received %lu, bad datagrams %lu, bad check word %lu, for other nodes %lu, lost %lu\n",
           cfgLport,
           cfgRhost.empty() ? "none (receive only)" : (cfgRhost + ":" + std::to_string(cfgRport)).c_str(),
           ccr,
           statTxPkts.load(), statTxLoop.load(), statTxErrs.load(), statTxOvf.load(),
           statRxPkts.load(), statRxBad.load(), statRxSum.load(), statRxFilt.load(), statRxLost.load());
}
