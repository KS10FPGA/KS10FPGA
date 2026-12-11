//******************************************************************************
//
//  KS10 Console Microcontroller
//
//! \brief
//!    DUP11 Interface Object
//!
//! \details
//!    This object allows the console to interact with the DUP11 Terminal
//!    Multiplexer.   This is mostly for testing the DUP11 from the console.
//!
//! \file
//!    dup11.cpp
//!
//! \author
//!    Rob Doyle - doyle (at) cox (dot) net
//
//******************************************************************************
//
// Copyright (C) 2013-2022 Rob Doyle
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

#include <atomic>
#include <deque>
#include <string>
#include <thread>
#include <vector>

#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <sys/socket.h>
#include <sys/time.h>

#include "uba.hpp"
#include "dup11.hpp"

//!
//! \brief
//!    Dump DUP11 registers
//!

void dup11_t::dumpRegs(void) {

    printf("KS10: Register Dump\n"
           "      UBAS  : %012llo\n"
           "      RXCSR : %06o\n"
           "      TXCSR : %06o\n"
           "      DUPCCR: 0x%08x\n"
           "      KMC11 : BSEL0 %06o BSEL2 %06o BSEL4 %06o BSEL6 %06o\n",
           uba.readCSR(),
           ks10_t::readIO16(addrRXCSR),
           ks10_t::readIO16(addrTXCSR),
           ks10_t::readDUPCCR(),
           ks10_t::readIO16(03760540),
           ks10_t::readIO16(03760542),
           ks10_t::readIO16(03760544),
           ks10_t::readIO16(03760546));
}


//
// DUP11 Line Bridge
//
// The FPGA line bridge (DUPLINE) replaces the DUP11's modem.  Every
// character the DUP11 transmits (sync characters, data and the hardware
// CRCs) is put in a FIFO for the console; characters the console writes to
// another FIFO are shifted into the DUP11 receiver.
//
// This thread carries the line over TCP using the same wire format as SIMH's
// DUP11/DMC11 and PyDECnet's "DDCMP --mode tcp" circuits: a plain byte
// stream of complete DDCMP messages, each with its header CRC and (for data
// and maintenance messages) its data CRC, with no sync characters and no
// other framing.  Like SIMH, the bridge both listens for a connection and,
// when it has a peer address, tries to connect to it; whichever succeeds
// first is used.
//

namespace {

    const uint8_t SYN = 0x96;                   // DDCMP sync character
    const uint8_t SOH = 0x81;                   // DDCMP data message
    const uint8_t ENQ = 0x05;                   // DDCMP control message
    const uint8_t DLE = 0x90;                   // DDCMP maintenance message

    //
    // DDCMP CRC-16 (x^16 + x^15 + x^2 + 1, LSB first).  The CRC of a message
    // followed by its CRC is zero.
    //

    uint16_t ddcmpCRC(const uint8_t *buf, size_t len) {
        uint16_t crc = 0;
        while (len--) {
            crc ^= *buf++;
            for (int i = 0; i < 8; i++) {
                crc = (crc & 1) ? ((crc >> 1) ^ 0xa001) : (crc >> 1);
            }
        }
        return crc;
    }

    //
    // Find DDCMP messages in a byte stream.  Bytes between messages (sync
    // characters, mark idle or noise) are ignored.  A message whose header
    // CRC is bad is discarded because its length can't be trusted.
    //

    class framer_t {
        public:
            std::vector<uint8_t> msg;
            unsigned long badHeaders = 0;

            void reset(void) {
                msg.clear();
                need = 0;
            }

            //
            // Returns true when msg holds a complete message.
            //

            bool feed(uint8_t c) {
                if (msg.empty()) {
                    if ((c != SOH) && (c != ENQ) && (c != DLE)) {
                        return false;
                    }
                    msg.push_back(c);
                    need = 8;
                    return false;
                }
                msg.push_back(c);
                if (msg.size() == 8) {
                    if (ddcmpCRC(msg.data(), 8) != 0) {
                        badHeaders += 1;
                        reset();
                        return false;
                    }
                    if (msg[0] == ENQ) {
                        return true;
                    }
                    need = 8 + (((msg[2] & 0x3f) << 8) | msg[1]) + 2;
                }
                return msg.size() == need;
            }

        private:
            size_t need = 0;
    };

    //
    // Line speeds (bits per second) and the FPGA speed codes
    //

    const struct {
        unsigned int bps;
        unsigned int code;
    } speeds[] = {
        {   9600, 0},
        {  19200, 1},
        {  38400, 2},
        {  56000, 3},
        {  64000, 4},
        { 128000, 5},
        { 256000, 6},
        { 500000, 7},
        {1000000, 8},
    };

    //
    // Configuration and state shared with the bridge thread
    //

    std::atomic<bool> running(false);           // Bridge thread should run
    std::atomic<bool> active(false);            // Bridge thread is running
    std::atomic<bool> connected(false);         // TCP connection is up
    std::atomic<bool> trace(false);             // Print each message

    unsigned int cfgLport;                      // Local (listen) port
    unsigned int cfgRport;                      // Remote port
    unsigned int cfgSpeed;                      // Line speed (bps)
    std::string  cfgRhost;                      // Remote host
    char         peerName[64];                  // Connected peer

    std::atomic<unsigned long> statTxMsgs(0);   // Messages sent to the peer
    std::atomic<unsigned long> statRxMsgs(0);   // Messages received from the peer
    std::atomic<unsigned long> statTxDrops(0);  // Messages discarded while not connected
    std::atomic<unsigned long> statTxAborts(0); // Transmitter aborts (underruns)
    std::atomic<unsigned long> statTxOvf(0);    // TX FIFO overflows
    std::atomic<unsigned long> statTxBadHdr(0); // Bad header CRCs from the DUP11
    std::atomic<unsigned long> statRxBadHdr(0); // Bad header CRCs from the peer
    std::atomic<unsigned long> statConnects(0); // Connections made

    //
    // Set the modem signals the DUP11 sees.  DSR is on while the bridge is
    // attached.  DCD and CTS (CTS is also gated by RTS in the FPGA) are on
    // while the TCP connection is up.
    //

    void setModem(bool dsr, bool up) {
        uint32_t dupccr = ks10_t::readDUPCCR();
        dupccr &= ~(ks10_t::dupCTS | ks10_t::dupDSR | ks10_t::dupDCD);
        if (dsr) {
            dupccr |= ks10_t::dupDSR;
        }
        if (up) {
            dupccr |= ks10_t::dupCTS | ks10_t::dupDCD;
        }
        ks10_t::writeDUPCCR(dupccr);
    }

    void printMsg(const char *dir, const std::vector<uint8_t> &msg) {
        printf("KS10: DUP11 %s %4zu:", dir, msg.size());
        for (size_t i = 0; (i < msg.size()) && (i < 20); i++) {
            printf(" %02x", msg[i]);
        }
        printf("%s\n", msg.size() > 20 ? " ..." : "");
    }

    void setNonBlocking(int fd) {
        fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
    }

    int makeListener(unsigned int port) {
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd < 0) {
            return -1;
        }
        int one = 1;
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_addr.s_addr = htonl(INADDR_ANY);
        sa.sin_port = htons(port);
        if ((bind(fd, reinterpret_cast<struct sockaddr *>(&sa), sizeof(sa)) < 0) || (listen(fd, 1) < 0)) {
            printf("KS10: DUP11 line: unable to listen on port %u: %s\n", port, strerror(errno));
            close(fd);
            return -1;
        }
        setNonBlocking(fd);
        return fd;
    }

    //
    // Start a non-blocking connection to the peer.  Returns the socket, or
    // -1 if it couldn't be started.
    //
    // The console is statically linked, so looking up a host name may not
    // work on the board.  A numeric IP address always works.
    //

    int startConnect(void) {
        struct sockaddr_in sa;
        memset(&sa, 0, sizeof(sa));
        sa.sin_family = AF_INET;
        sa.sin_port = htons(cfgRport);
        if (inet_pton(AF_INET, cfgRhost.c_str(), &sa.sin_addr) != 1) {
            struct addrinfo hints;
            struct addrinfo *res = NULL;
            memset(&hints, 0, sizeof(hints));
            hints.ai_family = AF_INET;
            hints.ai_socktype = SOCK_STREAM;
            if ((getaddrinfo(cfgRhost.c_str(), NULL, &hints, &res) != 0) || (res == NULL)) {
                static bool warned = false;
                if (!warned) {
                    printf("KS10: DUP11 line: unable to look up \"%s\".  Use an IP address.\n", cfgRhost.c_str());
                    warned = true;
                }
                return -1;
            }
            sa.sin_addr = reinterpret_cast<struct sockaddr_in *>(res->ai_addr)->sin_addr;
            freeaddrinfo(res);
        }
        int fd = socket(AF_INET, SOCK_STREAM, 0);
        if (fd >= 0) {
            setNonBlocking(fd);
            if ((connect(fd, reinterpret_cast<struct sockaddr *>(&sa), sizeof(sa)) < 0) && (errno != EINPROGRESS)) {
                close(fd);
                fd = -1;
            }
        }
        return fd;
    }

    double now(void) {
        struct timeval tv;
        gettimeofday(&tv, NULL);
        return tv.tv_sec + tv.tv_usec / 1e6;
    }

    //
    // The bridge thread
    //

    void bridgeThread(void) {

        unsigned int code = 0;
        for (auto &s : speeds) {
            if (s.bps == cfgSpeed) {
                code = s.code;
            }
        }
        const uint32_t ctl = ks10_t::duplcrENABLE | (code << 20);

        int lfd = (cfgLport != 0) ? makeListener(cfgLport) : -1;
        int cfd = -1;                           // Connected socket
        int pfd = -1;                           // Connection in progress
        double nextTry = 0;

        framer_t txFramer;                      // DUP11 -> network
        framer_t rxFramer;                      // network -> DUP11
        std::vector<uint8_t> netOut;            // Bytes waiting for the socket
        std::deque<uint8_t>  lineOut;           // Bytes waiting for the RX FIFO
        uint8_t buf[4096];

        ks10_t::writeDUPLCR(ctl | ks10_t::duplcrTXOVF);
        setModem(true, false);

        auto disconnect = [&](const char *why) {
            close(cfd);
            cfd = -1;
            connected = false;
            printf("KS10: DUP11 line disconnected (%s).\n", why);
            setModem(true, false);
            txFramer.reset();
            rxFramer.reset();
            netOut.clear();
            lineOut.clear();
        };

        while (running) {

            bool busy = false;

            //
            // Connection management
            //

            if (cfd < 0) {
                if (lfd >= 0) {
                    struct sockaddr_in sa;
                    socklen_t len = sizeof(sa);
                    int fd = accept(lfd, reinterpret_cast<struct sockaddr *>(&sa), &len);
                    if (fd >= 0) {
                        cfd = fd;
                        snprintf(peerName, sizeof(peerName), "%s:%u", inet_ntoa(sa.sin_addr), ntohs(sa.sin_port));
                    }
                }
                if ((cfd < 0) && (pfd < 0) && !cfgRhost.empty() && (now() >= nextTry)) {
                    pfd = startConnect();
                    nextTry = now() + 5.0;
                }
                if ((cfd < 0) && (pfd >= 0)) {
                    struct pollfd p = {pfd, POLLOUT, 0};
                    if (poll(&p, 1, 0) > 0) {
                        int err = 0;
                        socklen_t len = sizeof(err);
                        getsockopt(pfd, SOL_SOCKET, SO_ERROR, &err, &len);
                        if (err == 0) {
                            cfd = pfd;
                            snprintf(peerName, sizeof(peerName), "%s:%u", cfgRhost.c_str(), cfgRport);
                        } else {
                            close(pfd);
                        }
                        pfd = -1;
                    }
                }
                if (cfd >= 0) {
                    if (pfd >= 0) {
                        close(pfd);
                        pfd = -1;
                    }
                    setNonBlocking(cfd);
                    int one = 1;
                    setsockopt(cfd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof(one));
                    connected = true;
                    statConnects++;
                    printf("KS10: DUP11 line connected to %s.\n", peerName);
                    txFramer.reset();
                    rxFramer.reset();
                    netOut.clear();
                    lineOut.clear();
                    setModem(true, true);
                }
            } else if (lfd >= 0) {

                //
                // Refuse other connections while connected
                //

                int fd = accept(lfd, NULL, NULL);
                if (fd >= 0) {
                    close(fd);
                }
            }

            //
            // DUP11 transmitter to the network
            //

            if (ks10_t::readDUPLCR() & ks10_t::duplcrTXOVF) {
                statTxOvf++;
                ks10_t::writeDUPLCR(ctl | ks10_t::duplcrTXOVF);
            }

            for (int n = 0; n < 1024; n++) {
                uint32_t lcr = ks10_t::readDUPLTX();
                if (!(lcr & ks10_t::dupltxVALID)) {
                    break;
                }
                busy = true;
                if (lcr & ks10_t::duplcrTXABRT) {
                    if (!txFramer.msg.empty()) {
                        statTxAborts++;
                    }
                    txFramer.reset();
                    continue;
                }
                if (txFramer.feed(lcr & ks10_t::duplcrDATA)) {
                    if (trace) {
                        printMsg("TX", txFramer.msg);
                    }
                    if (cfd >= 0) {
                        netOut.insert(netOut.end(), txFramer.msg.begin(), txFramer.msg.end());
                        statTxMsgs++;
                    } else {
                        statTxDrops++;
                    }
                    txFramer.reset();
                }
            }
            statTxBadHdr = txFramer.badHeaders;

            if ((cfd >= 0) && !netOut.empty()) {
                ssize_t len = send(cfd, netOut.data(), netOut.size(), MSG_NOSIGNAL);
                if (len > 0) {
                    netOut.erase(netOut.begin(), netOut.begin() + len);
                    busy = true;
                } else if ((len < 0) && (errno != EAGAIN) && (errno != EWOULDBLOCK)) {
                    disconnect(strerror(errno));
                }
            }

            //
            // Network to the DUP11 receiver.  Each message is preceded by
            // sync characters so the DUP11 receiver can synchronize.
            //

            if ((cfd >= 0) && (lineOut.size() < 65536)) {
                ssize_t len = recv(cfd, buf, sizeof(buf), 0);
                if (len > 0) {
                    busy = true;
                    for (ssize_t i = 0; i < len; i++) {
                        if (rxFramer.feed(buf[i])) {
                            if (trace) {
                                printMsg("RX", rxFramer.msg);
                            }
                            statRxMsgs++;
                            for (int j = 0; j < 4; j++) {
                                lineOut.push_back(SYN);
                            }
                            lineOut.insert(lineOut.end(), rxFramer.msg.begin(), rxFramer.msg.end());
                            rxFramer.reset();
                        }
                    }
                } else if (len == 0) {
                    disconnect("closed by peer");
                } else if ((errno != EAGAIN) && (errno != EWOULDBLOCK)) {
                    disconnect(strerror(errno));
                }
            }
            statRxBadHdr = rxFramer.badHeaders;

            while (!lineOut.empty()) {
                uint32_t lcr = ks10_t::readDUPLCR();
                if (lcr & ks10_t::duplcrRXF) {
                    break;
                }
                size_t count = (lcr & ks10_t::duplcrRXE) ? 1000 : 1;
                while ((count-- > 0) && !lineOut.empty()) {
                    ks10_t::writeDUPLCR(ctl | ks10_t::duplcrRXPUSH | lineOut.front());
                    lineOut.pop_front();
                }
                busy = true;
            }

            if (!busy) {
                usleep(1000);
            }
        }

        if (cfd >= 0) {
            close(cfd);
        }
        if (pfd >= 0) {
            close(pfd);
        }
        if (lfd >= 0) {
            close(lfd);
        }
        connected = false;
        setModem(false, false);
        ks10_t::writeDUPLCR(0);
        active = false;
    }
}

//!
//! \brief
//!    Check a line speed
//!
//! \param bps -
//!    Line speed in bits per second
//!
//! \returns
//!    True if the FPGA supports the speed.
//!

bool dupline_t::validSpeed(unsigned int bps) {
    for (auto &s : speeds) {
        if (s.bps == bps) {
            return true;
        }
    }
    return false;
}

//!
//! \brief
//!    Print the supported line speeds
//!

void dupline_t::printSpeeds(void) {
    for (auto &s : speeds) {
        printf(" %u", s.bps);
    }
}

//!
//! \brief
//!    Attach the DUP11 to a DDCMP over TCP peer
//!
//! \param lport -
//!    Port to listen on for the peer's connection, or zero to not listen.
//!
//! \param rhost -
//!    Peer's host name or address, or NULL to not connect to the peer.
//!
//! \param rport -
//!    Peer's port.
//!
//! \param speed -
//!    Line speed in bits per second.
//!
//! \param trc -
//!    Print each message when true.
//!
//! \returns
//!    True if the bridge was started.
//!

bool dupline_t::attach(unsigned int lport, const char *rhost, unsigned int rport, unsigned int speed, bool trc) {
    if (active) {
        printf("KS10: DUP11 line is already attached.  Detach it first.\n");
        return false;
    }
    if (ks10_t::readDUPCCR() & ks10_t::dupH325) {
        printf("KS10: DUP11 line: the H325 loopback is installed, so the line is looped back.\n"
               "      Remove it with \"dup config --loop=false\".\n");
    }
    cfgLport = lport;
    cfgRhost = rhost ? rhost : "";
    cfgRport = rport;
    cfgSpeed = speed;
    trace    = trc;
    peerName[0] = 0;
    statTxMsgs = statRxMsgs = statTxDrops = statTxAborts = statTxOvf = 0;
    statTxBadHdr = statRxBadHdr = statConnects = 0;
    running = true;
    active  = true;
    std::thread(bridgeThread).detach();
    return true;
}

//!
//! \brief
//!    Detach the DUP11 from the network
//!

void dupline_t::detach(void) {
    if (!active) {
        printf("KS10: DUP11 line is not attached.\n");
        return;
    }
    running = false;
    while (active) {
        usleep(1000);
    }
    printf("KS10: DUP11 line detached.\n");
}

//!
//! \brief
//!    Turn message tracing on or off
//!

void dupline_t::setTrace(bool trc) {
    trace = trc;
}

//!
//! \brief
//!    Print the line bridge status
//!

void dupline_t::status(void) {
    if (!active) {
        printf("      Line  : not attached\n");
        return;
    }
    uint32_t lcr = ks10_t::readDUPLCR();
    printf("      Line  : attached at %u bps, %s%s\n"
           "      Listen: %s\n"
           "      Peer  : %s\n"
           "      DUPLCR: 0x%08x\n"
           "      Messages sent %lu, received %lu, discarded while down %lu\n"
           "      Aborts %lu, TX overflows %lu, bad header CRC from DUP11 %lu / from peer %lu\n"
           "      Connections %lu\n",
           cfgSpeed, connected ? "connected to " : "not connected", connected ? peerName : "",
           cfgLport ? std::to_string(cfgLport).c_str() : "no",
           cfgRhost.empty() ? "none (listen only)" : (cfgRhost + ":" + std::to_string(cfgRport)).c_str(),
           lcr,
           statTxMsgs.load(), statRxMsgs.load(), statTxDrops.load(),
           statTxAborts.load(), statTxOvf.load(), statTxBadHdr.load(), statRxBadHdr.load(),
           statConnects.load());
}
