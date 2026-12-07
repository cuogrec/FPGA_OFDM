/* net.h -- Ethernet link of the OFDM33 receiver (milestone M3).
 *
 * The board is a TCP server on 192.168.1.10:5000 (static IP, no DHCP) and
 * accepts ONE client. Packets follow eth/ofdm33_ethernet_lwip.md, appendix A
 * (protocol version 1); the PC side is pc/Ofdm33Monitor and its fake board
 * pc/Ofdm33Monitor/tools/fake_board.py.
 *
 * The rest of the app never calls lwIP: it only uses the functions below, all
 * of them from the main loop. net_send() only copies into a 64 KB ring and
 * never waits; net_pump() moves ring data into TCP when TCP has room.
 */
#ifndef NET_H
#define NET_H

#include <stdint.h>

#define NET_PORT        5000
#define NET_RING_SIZE   (64u * 1024u)        /* power of two */

/* packet types (appendix A) */
#define PKT_BASEBAND    1u     /* M4: int16 I/Q interleaved                  */
#define PKT_PAYLOAD     2u     /* decoded frame bytes after Viterbi           */
#define PKT_STATUS      3u     /* status_t                                    */
#define PKT_LOG         4u     /* UTF-8 text, no terminating zero             */

/* 24-byte header, little-endian, every field naturally aligned (no packing). */
typedef struct {
    char     magic[4];         /* "OF33"                                       */
    uint8_t  version;          /* 1                                            */
    uint8_t  type;             /* PKT_*                                        */
    uint16_t flags;            /* 0                                            */
    uint32_t seq;              /* +1 per packet, all types share it, also
                                  counts packets that were dropped             */
    uint32_t length;           /* payload bytes that follow                    */
    uint64_t sample_counter;   /* see current_sample_counter()                 */
} pkt_hdr_t;
_Static_assert(sizeof(pkt_hdr_t) == 24, "pkt_hdr_t must be 24 bytes");

/* payload of PKT_STATUS: one per frame (milestone M3) */
typedef struct {
    uint32_t frame_no;         /* frames synchronised since boot (gpio_stat sync
                                  counter, extended to 32 bit)                 */
    uint32_t i2s_dropped;      /* I2S samples dropped since boot (gpio_stat)   */
    uint32_t net_dropped;      /* packets not queued because the ring was full */
    int16_t  cfo_phase;        /* 2^13 = pi  (CFO Hz = cfo_phase / 8192 * 62.5) */
    uint8_t  crc_ok;           /* 1 = CRC correct                              */
    uint8_t  gain_shift;
    uint16_t viterbi_fixed;    /* channel bits corrected by Viterbi (0 for an
                                  uncoded frame)                               */
    uint16_t reserved;         /* 0                                            */
    uint32_t rmin;
} status_t;
_Static_assert(sizeof(status_t) == 24, "status_t must be 24 bytes");

int      net_init(void);       /* timer, lwIP, GEM3, listen on NET_PORT. 0 = ok */

/* Queue one whole packet (header + payload) or nothing. Returns 1 if queued,
 * 0 if dropped (ring full or no room); the seq number is used either way. */
int      net_send(uint8_t type, const void *payload, uint32_t len);
int      net_send_sc(uint8_t type, const void *payload, uint32_t len, uint64_t sample_counter);

void     net_pump(void);       /* ring -> TCP; tcp_output() after the writes   */
void     net_idle(void);       /* lwIP timers, link check, xemacif_input, net_pump.
                                  Main loop only, never from an lwIP callback   */

uint64_t current_sample_counter(void);

uint32_t net_dropped(void);    /* packets dropped since boot                   */
uint32_t net_sent(void);       /* packets queued since boot                    */
uint32_t net_seq(void);        /* next seq number                              */
int      net_client(void);     /* 1 = a PC is connected                        */
int      net_link_up(void);    /* 1 = Ethernet link up                         */
uint32_t net_link_changes(void); /* link down/up events seen since boot        */
const char *net_tick_source(void); /* "TTC" or "XTime (poll)"                  */

#endif
